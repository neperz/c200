import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/hub_models.dart';

class HubApi extends ChangeNotifier {
  static const _hubUrlKey = 'c200_hub_url';
  static const _remoteUrlKey = 'c200_remote_hub_url';
  static const _hubTokenKey = 'c200_hub_token';
  static const _demoPrefKey = 'c200_force_demo';
  static const _bakedRemoteUrl = String.fromEnvironment('C200_REMOTE_URL', defaultValue: '');
  static const _bakedToken = String.fromEnvironment('C200_HUB_TOKEN', defaultValue: '');

  String _hubUrl = _defaultHubUrl();
  String _remoteHubUrl = _bakedRemoteUrl;
  String _hubToken = _bakedToken;
  String? _detectedTunnelUrl;
  bool _forceDemo = false;
  HubStatus _status = HubStatus.demo();
  HubSettingsModel _settings = HubSettingsModel();
  List<TimelineItem> _timeline = [];
  List<PtzPreset> _presets = [];
  List<CameraInfo> _cameras = [];
  String _activeCameraId = 'cam-1';
  List<StorageDestination> _storageDestinations = [];
  String _activeStorageBaseDir = '';
  DailyDiary? _dailyDiary;
  bool _loadingTimeline = false;
  bool _loadingMoreTimeline = false;
  bool _hasMoreTimeline = false;
  int _timelineTotal = 0;
  String? _timelineDateFilter;
  List<Map<String, dynamic>> _timelineDates = [];

  String get hubUrl => _hubUrl;
  String get remoteHubUrl => _remoteHubUrl;
  String get hubToken => _hubToken;
  String? get detectedTunnelUrl => _detectedTunnelUrl;
  bool get forceDemo => _forceDemo;
  bool get isDemoMode => _forceDemo || !_status.online;
  HubStatus get status => _status;
  HubSettingsModel get settings => _settings;
  List<TimelineItem> get timeline => _timeline;
  List<PtzPreset> get presets => _presets;
  List<CameraInfo> get cameras => _cameras;
  String get activeCameraId => _activeCameraId;
  CameraInfo get activeCamera {
    if (_cameras.isEmpty) {
      return CameraInfo(
        id: 'cam-1',
        name: _status.cameraName,
        ip: _status.cameraIp,
        mjpegUrl: '/api/live/mjpeg',
        mosaicUrl: '/api/live/mjpeg?quality=mosaic',
        snapshotUrl: '/api/snapshot',
      );
    }
    return _cameras.firstWhere((c) => c.id == _activeCameraId, orElse: () => _cameras.first);
  }
  List<StorageDestination> get storageDestinations => _storageDestinations;
  String get activeStorageBaseDir => _activeStorageBaseDir;
  DailyDiary? get dailyDiary => _dailyDiary;
  bool get loadingTimeline => _loadingTimeline;
  bool get loadingMoreTimeline => _loadingMoreTimeline;
  bool get hasMoreTimeline => _hasMoreTimeline;
  int get timelineTotal => _timelineTotal;
  String? get timelineDateFilter => _timelineDateFilter;
  List<Map<String, dynamic>> get timelineDates => _timelineDates;

  static String _defaultHubUrl() {
    if (kIsWeb) {
      final host = Uri.base.host;
      if (host == 'localhost' || host == '127.0.0.1') {
        return 'http://localhost:8787';
      }
      if (Uri.base.port == 8787) {
        return '${Uri.base.scheme}://${Uri.base.host}:8787';
      }
      return 'http://192.168.0.37:8787';
    }
    return 'http://192.168.0.37:8787';
  }

  List<String> get _candidateHubUrls => <String>{
        _hubUrl,
        'http://192.168.0.37:8787',
        'http://192.168.15.14:8787',
        if (_remoteHubUrl.isNotEmpty) _remoteHubUrl,
        if (kIsWeb) 'http://localhost:8787',
      }.toList();

  Map<String, String> _authHeaders({bool json = false}) => {
        if (json) 'Content-Type': 'application/json',
        if (_hubToken.isNotEmpty) 'X-Hub-Token': _hubToken,
      };

  String resolveUrl(String path) {
    String url;
    if (path.startsWith('http://') || path.startsWith('https://')) {
      url = path;
    } else {
      final base = _hubUrl.endsWith('/') ? _hubUrl.substring(0, _hubUrl.length - 1) : _hubUrl;
      url = '$base$path';
    }
    if (_hubToken.isNotEmpty && !url.contains('token=')) {
      final sep = url.contains('?') ? '&' : '?';
      url = '$url${sep}token=${Uri.encodeQueryComponent(_hubToken)}';
    }
    return url;
  }

  String get liveMjpegUrl => resolveUrl(activeCamera.mjpegUrl);
  String get liveSnapshotUrl => resolveUrl(activeCamera.snapshotUrl);
  String get liveAudioUrl => resolveUrl('/api/cameras/${Uri.encodeComponent(activeCamera.id)}/audio');

  String mjpegUrlFor(CameraInfo cam, {bool mosaic = false}) =>
      resolveUrl(mosaic ? cam.mosaicUrl : cam.mjpegUrl);
  String snapshotUrlFor(CameraInfo cam) => resolveUrl(cam.snapshotUrl);

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final savedUrl = prefs.getString(_hubUrlKey);
    if (savedUrl != null && savedUrl.trim().isNotEmpty) {
      _hubUrl = savedUrl.trim();
    }
    final savedRemote = prefs.getString(_remoteUrlKey)?.trim() ?? '';
    _remoteHubUrl = savedRemote.isNotEmpty ? savedRemote : _bakedRemoteUrl;
    final savedToken = prefs.getString(_hubTokenKey)?.trim() ?? '';
    _hubToken = savedToken.isNotEmpty ? savedToken : _bakedToken;
    _forceDemo = prefs.getBool(_demoPrefKey) ?? false;
    await refreshAll();
  }

  Future<void> setRemoteConfig({String? remoteUrl, String? token}) async {
    final prefs = await SharedPreferences.getInstance();
    if (remoteUrl != null) {
      _remoteHubUrl = remoteUrl.trim().replaceAll(RegExp(r'/+$'), '');
      await prefs.setString(_remoteUrlKey, _remoteHubUrl);
    }
    if (token != null) {
      _hubToken = token.trim();
      await prefs.setString(_hubTokenKey, _hubToken);
    }
    notifyListeners();
  }

  Future<void> fetchTunnelInfo() async {
    if (isDemoMode) return;
    try {
      final resp = await http
          .get(Uri.parse(resolveUrl('/api/tunnel')), headers: _authHeaders())
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final url = data['tunnelUrl']?.toString();
        if (url != null && url.startsWith('https://')) {
          _detectedTunnelUrl = url;
          if (_remoteHubUrl.isEmpty || _remoteHubUrl.contains('.trycloudflare.com')) {
            _remoteHubUrl = url;
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_remoteUrlKey, url);
          }
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  Future<void> setHubUrl(String url) async {
    final cleaned = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleaned.isEmpty) return;
    _hubUrl = cleaned;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_hubUrlKey, _hubUrl);
    notifyListeners();
    await refreshAll();
  }

  Future<void> setForceDemo(bool value) async {
    _forceDemo = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_demoPrefKey, value);
    if (value) {
      _status = HubStatus.demo();
      _cameras = _buildDemoCameras();
      _activeCameraId = _cameras.first.id;
      _timeline = _buildDemoTimeline();
      _presets = _buildDemoPresets();
      notifyListeners();
    } else {
      await refreshAll();
    }
  }

  Future<void> refreshAll() async {
    if (_forceDemo) {
      _status = HubStatus.demo();
      _cameras = _buildDemoCameras();
      _activeCameraId = _cameras.first.id;
      _timeline = _buildDemoTimeline();
      _presets = _buildDemoPresets();
      notifyListeners();
      return;
    }

    await fetchStatus();
    if (_status.online) {
      await Future.wait([
        fetchCameras(),
        fetchSettings(),
        fetchTimeline(),
        fetchPresets(),
        fetchStorageDestinations(),
        fetchTunnelInfo(),
        fetchDailyDiary(),
      ]);
    } else {
      _cameras = _buildDemoCameras();
      _activeCameraId = _cameras.first.id;
      _timeline = _buildDemoTimeline();
      _presets = _buildDemoPresets();
      notifyListeners();
    }
  }

  Future<void> selectCamera(String cameraId) async {
    if (_activeCameraId == cameraId) return;
    _activeCameraId = cameraId;
    notifyListeners();
    await fetchPresets();
  }

  Future<void> fetchCameras() async {
    if (isDemoMode) {
      _cameras = _buildDemoCameras();
      notifyListeners();
      return;
    }
    try {
      final resp = await http
          .get(Uri.parse(resolveUrl('/api/cameras')))
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final list = (data['cameras'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(CameraInfo.fromJson)
            .toList();
        if (list.isNotEmpty) {
          _cameras = list;
          if (!_cameras.any((c) => c.id == _activeCameraId)) {
            _activeCameraId = _cameras.first.id;
          }
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  Future<bool> addCamera({
    required String name,
    required String ip,
    String streamPath = 'stream2',
    String? user,
    String? pass,
  }) async {
    if (isDemoMode) {
      final id = 'demo-${DateTime.now().millisecondsSinceEpoch}';
      _cameras = [
        ..._cameras,
        CameraInfo(
          id: id,
          name: name,
          ip: ip,
          streamPath: streamPath,
          mjpegUrl: '',
          mosaicUrl: '',
          snapshotUrl: '',
        ),
      ];
      notifyListeners();
      return true;
    }
    final resp = await http
        .post(
          Uri.parse(resolveUrl('/api/cameras')),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'name': name,
            'ip': ip,
            'streamPath': streamPath,
            if (user != null && user.isNotEmpty) 'user': user,
            if (pass != null && pass.isNotEmpty) 'pass': pass,
          }),
        )
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode == 200) {
      await fetchCameras();
      return true;
    }
    return false;
  }

  Future<bool> deleteCamera(String cameraId) async {
    if (_cameras.length <= 1) return false;
    if (isDemoMode) {
      _cameras = _cameras.where((c) => c.id != cameraId).toList();
      if (_activeCameraId == cameraId && _cameras.isNotEmpty) {
        _activeCameraId = _cameras.first.id;
      }
      notifyListeners();
      return true;
    }
    final resp = await http
        .delete(Uri.parse(resolveUrl('/api/cameras/${Uri.encodeComponent(cameraId)}')))
        .timeout(const Duration(seconds: 6));
    if (resp.statusCode == 200) {
      await fetchCameras();
      return true;
    }
    return false;
  }

  Future<bool> fetchStatus() async {
    if (_forceDemo) {
      _status = HubStatus.demo();
      notifyListeners();
      return false;
    }
    for (final candidate in _candidateHubUrls) {
      try {
        final base = candidate.endsWith('/') ? candidate.substring(0, candidate.length - 1) : candidate;
        final tokenQuery = _hubToken.isNotEmpty ? '?token=${Uri.encodeQueryComponent(_hubToken)}' : '';
        final resp = await http
            .get(Uri.parse('$base/api/status$tokenQuery'), headers: _authHeaders())
            .timeout(const Duration(seconds: 3));
        if (resp.statusCode == 200) {
          final json = jsonDecode(resp.body) as Map<String, dynamic>;
          _hubUrl = base;
          _status = HubStatus.fromJson(json);
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_hubUrlKey, _hubUrl);
          notifyListeners();
          return true;
        }
      } catch (_) {
        // try next candidate
      }
    }
    _status = HubStatus.demo();
    notifyListeners();
    return false;
  }

  Future<Map<String, dynamic>> testCamera() async {
    if (isDemoMode) {
      return {
        'ok': false,
        'error': 'Hub local offline. Conecte na mesma rede Wi-Fi ou inicie o Hub no Mac.',
      };
    }
    final resp = await http
        .get(Uri.parse(resolveUrl('/api/camera/test')))
        .timeout(const Duration(seconds: 12));
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  Future<void> fetchSettings() async {
    if (isDemoMode) return;
    try {
      final resp = await http
          .get(Uri.parse(resolveUrl('/api/settings')))
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        if (data['settings'] is Map<String, dynamic>) {
          _settings = HubSettingsModel.fromJson(data['settings'] as Map<String, dynamic>);
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  Future<bool> saveSettings(Map<String, dynamic> patch) async {
    if (isDemoMode) return false;
    final resp = await http
        .put(
          Uri.parse(resolveUrl('/api/settings')),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(patch),
        )
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['settings'] is Map<String, dynamic>) {
        _settings = HubSettingsModel.fromJson(data['settings'] as Map<String, dynamic>);
      }
      await fetchStatus();
      notifyListeners();
      return true;
    }
    return false;
  }

  Future<void> movePtz(double pan, double tilt, {int durationMs = 450}) async {
    if (isDemoMode) return;
    await http
        .post(
          Uri.parse(resolveUrl('/api/ptz/move')),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'pan': pan,
            'tilt': tilt,
            'durationMs': durationMs,
            'cameraId': _activeCameraId,
          }),
        )
        .timeout(const Duration(seconds: 5));
  }

  Future<void> stopPtz() async {
    if (isDemoMode) return;
    await http
        .post(
          Uri.parse(resolveUrl('/api/ptz/stop')),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'cameraId': _activeCameraId}),
        )
        .timeout(const Duration(seconds: 4));
  }

  Future<void> gotoHome() async {
    if (isDemoMode) return;
    await http
        .post(
          Uri.parse(resolveUrl('/api/ptz/home')),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'cameraId': _activeCameraId}),
        )
        .timeout(const Duration(seconds: 5));
  }

  Future<void> fetchPresets() async {
    if (isDemoMode) {
      _presets = _buildDemoPresets();
      notifyListeners();
      return;
    }
    try {
      final resp = await http
          .get(Uri.parse(resolveUrl('/api/ptz/presets?cameraId=${Uri.encodeComponent(_activeCameraId)}')))
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final list = (data['presets'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(PtzPreset.fromJson)
            .toList();
        _presets = list;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> gotoPreset(String token) async {
    if (isDemoMode) return;
    await http
        .post(
          Uri.parse(resolveUrl('/api/ptz/presets/${Uri.encodeComponent(token)}/goto')),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'cameraId': _activeCameraId}),
        )
        .timeout(const Duration(seconds: 5));
  }

  Future<void> savePreset(String name) async {
    if (isDemoMode) {
      _presets = [..._presets, PtzPreset(token: '${_presets.length + 1}', name: name)];
      notifyListeners();
      return;
    }
    await http
        .post(
          Uri.parse(resolveUrl('/api/ptz/presets')),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'name': name, 'cameraId': _activeCameraId}),
        )
        .timeout(const Duration(seconds: 6));
    await fetchPresets();
  }

  Future<TimelineItem?> captureSnapshot({String? cameraId}) async {
    final targetCam = cameraId ?? _activeCameraId;
    if (isDemoMode) {
      final now = DateTime.now();
      final demoItem = TimelineItem(
        id: 'demo_snap_${now.millisecondsSinceEpoch}',
        type: 'snapshot',
        date: _dateStr(now),
        timestamp: now,
        filename: 'snap_demo_${now.hour}-${now.minute}.jpg',
        sizeBytes: 145000,
        mediaUrl: '',
        thumbUrl: '',
        isDemo: true,
      );
      _timeline = [demoItem, ..._timeline];
      notifyListeners();
      return demoItem;
    }
    final resp = await http
        .post(
          Uri.parse(resolveUrl('/api/snapshots')),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'cameraId': targetCam}),
        )
        .timeout(const Duration(seconds: 12));
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['item'] is Map<String, dynamic>) {
        final item = TimelineItem.fromJson(data['item'] as Map<String, dynamic>);
        _timeline = [item, ..._timeline];
        notifyListeners();
        return item;
      }
    }
    return null;
  }

  Future<Uint8List?> fetchSnapshotBytes({String? relativeUrl}) async {
    if (isDemoMode) return null;
    try {
      final url = relativeUrl != null && relativeUrl.isNotEmpty
          ? resolveUrl(relativeUrl)
          : liveSnapshotUrl;
      final resp = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200 && resp.bodyBytes.length > 100) {
        return resp.bodyBytes;
      }
    } catch (_) {}
    return null;
  }

  Future<void> fetchTimeline({String? dateFilter}) async {
    _timelineDateFilter = dateFilter;
    _loadingTimeline = true;
    notifyListeners();
    try {
      if (isDemoMode) {
        _timeline = _buildDemoTimeline();
        _timelineTotal = _timeline.length;
        _hasMoreTimeline = false;
        _timelineDates = [];
      } else {
        final dateParam =
            (dateFilter != null && dateFilter.isNotEmpty) ? '&date=${Uri.encodeQueryComponent(dateFilter)}' : '';
        final resp = await http
            .get(Uri.parse(resolveUrl('/api/timeline?offset=0&limit=120$dateParam')), headers: _authHeaders())
            .timeout(const Duration(seconds: 10));
        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          _timeline = (data['items'] as List? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(TimelineItem.fromJson)
              .toList();
          _timelineTotal = (data['total'] as num? ?? _timeline.length).toInt();
          _hasMoreTimeline = data['hasMore'] == true;
          _timelineDates = (data['availableDates'] as List? ?? const [])
              .whereType<Map<String, dynamic>>()
              .toList();
        }
      }
    } catch (_) {
      if (_timeline.isEmpty) _timeline = _buildDemoTimeline();
    } finally {
      _loadingTimeline = false;
      notifyListeners();
    }
  }

  Future<void> fetchMoreTimeline() async {
    if (isDemoMode || _loadingMoreTimeline || _loadingTimeline || !_hasMoreTimeline) return;
    _loadingMoreTimeline = true;
    notifyListeners();
    try {
      final offset = _timeline.length;
      final dateParam = (_timelineDateFilter != null && _timelineDateFilter!.isNotEmpty)
          ? '&date=${Uri.encodeQueryComponent(_timelineDateFilter!)}'
          : '';
      final resp = await http
          .get(
            Uri.parse(resolveUrl('/api/timeline?offset=$offset&limit=120$dateParam')),
            headers: _authHeaders(),
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final more = (data['items'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(TimelineItem.fromJson)
            .toList();
        final existingIds = _timeline.map((e) => e.id).toSet();
        _timeline = [..._timeline, ...more.where((e) => !existingIds.contains(e.id))];
        _timelineTotal = (data['total'] as num? ?? _timeline.length).toInt();
        _hasMoreTimeline = data['hasMore'] == true;
      }
    } catch (_) {
    } finally {
      _loadingMoreTimeline = false;
      notifyListeners();
    }
  }

  Future<void> toggleRecording(bool enabled) async {
    if (isDemoMode) {
      _status = HubStatus(
        online: false,
        demoMode: true,
        cameraName: _status.cameraName,
        cameraIp: _status.cameraIp,
        lanIp: _status.lanIp,
        recording: enabled,
        totalBytes: _status.totalBytes,
        maxBytes: _status.maxBytes,
        videoCount: _status.videoCount,
        snapshotCount: _status.snapshotCount,
        aiProvider: _status.aiProvider,
        aiModel: _status.aiModel,
      );
      notifyListeners();
      return;
    }
    await http
        .post(
          Uri.parse(resolveUrl('/api/recording/toggle')),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'enabled': enabled}),
        )
        .timeout(const Duration(seconds: 5));
    await fetchStatus();
  }

  Future<void> deleteItem(String id) async {
    _timeline = _timeline.where((e) => e.id != id).toList();
    notifyListeners();
    if (!isDemoMode) {
      await http
          .delete(Uri.parse(resolveUrl('/api/timeline/${Uri.encodeComponent(id)}')))
          .timeout(const Duration(seconds: 5));
    }
  }

  Future<void> deleteItems(Iterable<String> ids) async {
    final idSet = ids.toSet();
    if (idSet.isEmpty) return;
    _timeline = _timeline.where((e) => !idSet.contains(e.id)).toList();
    notifyListeners();
    if (!isDemoMode) {
      await Future.wait(
        idSet.map(
          (id) => http
              .delete(Uri.parse(resolveUrl('/api/timeline/${Uri.encodeComponent(id)}')))
              .timeout(const Duration(seconds: 6))
              .catchError((_) => http.Response('', 500)),
        ),
      );
    }
  }

  Future<void> nativeShareItems(List<TimelineItem> items) async {
    if (items.isEmpty) return;
    final lines = items.map((e) {
      final kind = e.isVideo ? '🎬 Vídeo' : '📸 Foto';
      final ai = e.aiSummary != null ? ' — ${e.aiSummary!.title}' : '';
      return '$kind ${e.filename}$ai';
    }).join('\n');
    final text = 'Registros da câmera ${activeCamera.name} (${items.length}):\n$lines';

    final files = <XFile>[];
    for (final item in items.take(8)) {
      if (item.isDemo) continue;
      final url = item.isVideo ? item.thumbUrl : item.mediaUrl;
      final bytes = await fetchSnapshotBytes(relativeUrl: url);
      if (bytes != null && bytes.isNotEmpty) {
        files.add(
          XFile.fromData(
            bytes,
            mimeType: 'image/jpeg',
            name: item.filename.replaceAll('.mp4', '.jpg'),
          ),
        );
      }
    }

    if (files.isNotEmpty) {
      await SharePlus.instance.share(ShareParams(files: files, text: text));
    } else {
      await SharePlus.instance.share(ShareParams(text: text));
    }
  }

  Future<AiSummary> summarizeItem(String itemId, {String? prompt}) async {
    if (isDemoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 900));
      final summary = AiSummary(
        id: itemId,
        title: 'Movimento tranquilo na sala ✨',
        summary:
            'A câmera Tapo C200 registrou boa iluminação e ambiente calmo. Um breve movimento passou próximo à entrada sem sinal de alerta.',
        alertLevel: 'activity',
        tags: const ['sala', 'movimento-leve', 'demo-ia'],
        events: const [
          AiEvent(time: '00:02', icon: '👀', description: 'Enquadramento nítido e estável.'),
          AiEvent(time: '00:14', icon: '🚶', description: 'Passagem rápida próxima à porta.'),
          AiEvent(time: '00:26', icon: '✅', description: 'Ambiente volta ao repouso.'),
        ],
        generatedAt: DateTime.now(),
        provider: 'demo',
      );
      _attachSummary(itemId, summary);
      return summary;
    }

    final resp = await http
        .post(
          Uri.parse(resolveUrl('/api/ai/summarize')),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'itemId': itemId, if (prompt != null && prompt.isNotEmpty) 'prompt': prompt}),
        )
        .timeout(const Duration(seconds: 35));

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['error'] ?? 'Falha ao gerar resumo com IA.');
    }
    final summary = AiSummary.fromJson(data['summary'] as Map<String, dynamic>);
    _attachSummary(itemId, summary);
    return summary;
  }

  void _attachSummary(String itemId, AiSummary summary) {
    _timeline = _timeline.map((e) => e.id == itemId ? e.copyWith(aiSummary: summary) : e).toList();
    notifyListeners();
  }

  Future<void> sendTalkAudio(Uint8List audioBytes, {String ext = 'm4a'}) async {
    if (isDemoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return;
    }
    final resp = await http
        .post(
          Uri.parse(resolveUrl('/api/talk/audio')),
          headers: _authHeaders(json: true),
          body: jsonEncode({
            'audioBase64': base64Encode(audioBytes),
            'ext': ext,
            'cameraId': _activeCameraId,
          }),
        )
        .timeout(const Duration(seconds: 25));
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['error'] ?? 'Falha ao enviar áudio para a câmera.');
    }
  }

  Future<void> sendTalkTts(String text) async {
    if (isDemoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return;
    }
    final resp = await http
        .post(
          Uri.parse(resolveUrl('/api/talk/tts')),
          headers: _authHeaders(json: true),
          body: jsonEncode({
            'text': text,
            'cameraId': _activeCameraId,
          }),
        )
        .timeout(const Duration(seconds: 25));
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['error'] ?? 'Falha ao falar na câmera.');
    }
  }

  Future<void> setSpeakerVolume(int volumePercent) async {
    final clamped = volumePercent.clamp(20, 250);
    _status = HubStatus(
      online: _status.online,
      demoMode: _status.demoMode,
      cameraName: _status.cameraName,
      cameraIp: _status.cameraIp,
      lanIp: _status.lanIp,
      recording: _status.recording,
      totalBytes: _status.totalBytes,
      maxBytes: _status.maxBytes,
      videoCount: _status.videoCount,
      snapshotCount: _status.snapshotCount,
      aiProvider: _status.aiProvider,
      aiModel: _status.aiModel,
      speakerVolume: clamped,
      alarmArmed: _status.alarmArmed,
    );
    notifyListeners();
    if (!isDemoMode) {
      await saveSettings({'speakerVolume': clamped});
    }
  }

  Future<void> setAlarmArmed(bool armed) async {
    _status = HubStatus(
      online: _status.online,
      demoMode: _status.demoMode,
      cameraName: _status.cameraName,
      cameraIp: _status.cameraIp,
      lanIp: _status.lanIp,
      recording: armed ? true : _status.recording,
      totalBytes: _status.totalBytes,
      maxBytes: _status.maxBytes,
      videoCount: _status.videoCount,
      snapshotCount: _status.snapshotCount,
      aiProvider: _status.aiProvider,
      aiModel: _status.aiModel,
      speakerVolume: _status.speakerVolume,
      alarmArmed: armed,
    );
    notifyListeners();
    if (!isDemoMode) {
      await http
          .post(
            Uri.parse(resolveUrl('/api/alarm/arm')),
            headers: _authHeaders(json: true),
            body: jsonEncode({'armed': armed}),
          )
          .timeout(const Duration(seconds: 6));
      await fetchStatus();
    }
  }

  Future<void> triggerSiren({int durationSeconds = 5, String? sound}) async {
    if (isDemoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      return;
    }
    final resp = await http
        .post(
          Uri.parse(resolveUrl('/api/alarm/siren')),
          headers: _authHeaders(json: true),
          body: jsonEncode({
            'cameraId': _activeCameraId,
            'durationSeconds': durationSeconds,
            'sound': ?sound,
          }),
        )
        .timeout(const Duration(seconds: 25));
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['error'] ?? 'Falha ao disparar som na câmera.');
    }
  }

  Future<void> setAlarmSound(String sound) async {
    if (!isDemoMode) {
      await http
          .post(
            Uri.parse(resolveUrl('/api/alarm/arm')),
            headers: _authHeaders(json: true),
            body: jsonEncode({'armed': _status.alarmArmed, 'alarmSound': sound}),
          )
          .timeout(const Duration(seconds: 6));
      await fetchStatus();
    }
  }

  Future<void> setPrivacyMode(bool enabled) async {
    if (!isDemoMode) {
      await http
          .post(
            Uri.parse(resolveUrl('/api/privacy/toggle')),
            headers: _authHeaders(json: true),
            body: jsonEncode({'enabled': enabled, 'cameraId': _activeCameraId}),
          )
          .timeout(const Duration(seconds: 8));
      await fetchStatus();
    }
  }

  Future<void> setPatrolEnabled(bool enabled) async {
    if (!isDemoMode) {
      await http
          .post(
            Uri.parse(resolveUrl('/api/patrol/toggle')),
            headers: _authHeaders(json: true),
            body: jsonEncode({'enabled': enabled}),
          )
          .timeout(const Duration(seconds: 6));
      await fetchStatus();
    }
  }

  Future<void> setSoundDetectionEnabled(bool enabled) async {
    if (!isDemoMode) {
      await http
          .post(
            Uri.parse(resolveUrl('/api/sound-detect/toggle')),
            headers: _authHeaders(json: true),
            body: jsonEncode({'enabled': enabled}),
          )
          .timeout(const Duration(seconds: 6));
      await fetchStatus();
    }
  }

  Future<String> generateTimelapse() async {
    if (isDemoMode) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      return 'Timelapse Demo (15s)';
    }
    final resp = await http
        .post(Uri.parse(resolveUrl('/api/timelapse/generate')), headers: _authHeaders())
        .timeout(const Duration(seconds: 45));
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['error'] ?? 'Falha ao gerar Timelapse.');
    }
    await fetchTimeline();
    return '${data['frameCount']} frames -> ${data['filename']}';
  }

  Future<void> fetchDailyDiary() async {
    if (isDemoMode) {
      _dailyDiary = DailyDiary(
        date: _dateStr(DateTime.now()),
        cameraName: activeCamera.name,
        totalEvents: 12,
        videos: 8,
        snapshots: 4,
        peakHourLabel: '14h (4x)',
        aiHighlights: const ['Chegada na porta principal 🚪', 'Pet descansando no sofá 🐾'],
      );
      notifyListeners();
      return;
    }
    try {
      final resp = await http
          .get(Uri.parse(resolveUrl('/api/ai/daily-diary')), headers: _authHeaders())
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        if (data['diary'] is Map<String, dynamic>) {
          _dailyDiary = DailyDiary.fromJson(data['diary'] as Map<String, dynamic>);
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  Future<void> stopSiren() async {
    if (isDemoMode) return;
    await http
        .post(Uri.parse(resolveUrl('/api/alarm/siren/stop')), headers: _authHeaders())
        .timeout(const Duration(seconds: 4));
  }

  Future<Map<String, dynamic>> fetchTvStatus() async {
    if (isDemoMode) {
      return {
        'online': true,
        'powerState': 'on',
        'name': 'tv julu',
        'model': 'UN58U8000HGXZD',
        'ip': '192.168.0.4',
        'mac': 'CC:20:AC:FA:C0:40',
        'paired': true,
      };
    }
    final resp = await http
        .get(Uri.parse(resolveUrl('/api/tv/status')), headers: _authHeaders())
        .timeout(const Duration(seconds: 5));
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return (data['tv'] as Map<String, dynamic>?) ?? {};
  }

  Future<void> pairTv() async {
    if (isDemoMode) return;
    final resp = await http
        .post(Uri.parse(resolveUrl('/api/tv/pair')), headers: _authHeaders())
        .timeout(const Duration(seconds: 28));
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['error'] ?? 'Falha ao parear TV.');
    }
  }

  Future<void> wakeTv() async {
    if (isDemoMode) return;
    final resp = await http
        .post(Uri.parse(resolveUrl('/api/tv/wake')), headers: _authHeaders())
        .timeout(const Duration(seconds: 6));
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['error'] ?? 'Falha ao enviar Wake-on-LAN.');
    }
  }

  Future<void> sendTvKey(String key) async {
    if (isDemoMode) return;
    final resp = await http
        .post(
          Uri.parse(resolveUrl('/api/tv/key')),
          headers: _authHeaders(json: true),
          body: jsonEncode({'key': key}),
        )
        .timeout(const Duration(seconds: 18));
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['error'] ?? 'Falha ao enviar tecla para TV.');
    }
  }

  Future<void> launchTvApp(String appId, {String? url}) async {
    if (isDemoMode) return;
    final resp = await http
        .post(
          Uri.parse(resolveUrl('/api/tv/app')),
          headers: _authHeaders(json: true),
          body: jsonEncode({'appId': appId, 'url': ?url}),
        )
        .timeout(const Duration(seconds: 18));
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['error'] ?? 'Falha ao abrir app na TV.');
    }
  }

  Future<void> openCameraOnTv() async {
    if (isDemoMode) return;
    final resp = await http
        .post(Uri.parse(resolveUrl('/api/tv/open-camera')), headers: _authHeaders())
        .timeout(const Duration(seconds: 18));
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['error'] ?? 'Falha ao abrir câmera na TV.');
    }
  }

  Future<void> shareViaWhatsApp({required String text, String? phone}) async {
    final targetPhone = (phone ?? _settings.whatsappDefaultNumber).replaceAll(RegExp(r'\D'), '');
    final encoded = Uri.encodeComponent(text);
    final url = targetPhone.isNotEmpty
        ? 'https://wa.me/$targetPhone?text=$encoded'
        : 'https://wa.me/?text=$encoded';
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  Future<void> shareViaEmail({
    required String subject,
    required String message,
    String? to,
    String? itemId,
    bool attachLiveSnapshot = false,
  }) async {
    if (!isDemoMode && _settings.hasSmtpPass) {
      final resp = await http
          .post(
            Uri.parse(resolveUrl('/api/share/email')),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'to': to ?? _settings.emailDefaultTo,
              'subject': subject,
              'message': message,
              'itemId': itemId,
              'attachLiveSnapshot': attachLiveSnapshot,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) return;
    }
    // Fallback to mailto: so it ALWAYS works even without SMTP configured!
    final target = to ?? _settings.emailDefaultTo;
    final mailto = Uri(
      scheme: 'mailto',
      path: target,
      queryParameters: {'subject': subject, 'body': message},
    );
    await launchUrl(mailto, mode: LaunchMode.externalApplication);
  }

  Future<void> fetchStorageDestinations() async {
    if (isDemoMode) return;
    try {
      final resp = await http
          .get(Uri.parse(resolveUrl('/api/storage/destinations')))
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        _storageDestinations = (data['destinations'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(StorageDestination.fromJson)
            .toList();
        _activeStorageBaseDir = (data['activeBaseDir'] ?? '').toString();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> shareToExternalAiApp({
    String? relativeImageUrl,
    String? customPrompt,
    String? openWebUrl,
  }) async {
    final prompt = (customPrompt != null && customPrompt.trim().isNotEmpty)
        ? customPrompt.trim()
        : 'Analise esta imagem da minha câmera residencial Tapo C200. Resuma de forma rápida e clara o que está acontecendo, se há pessoas, pets ou qualquer alerta.';

    await Clipboard.setData(ClipboardData(text: prompt));

    if (openWebUrl != null) {
      await launchUrl(Uri.parse(openWebUrl), mode: LaunchMode.externalApplication);
      return;
    }

    final bytes = await fetchSnapshotBytes(relativeUrl: relativeImageUrl);
    await nativeShare(
      text: prompt,
      imageBytes: bytes,
      filename: 'c200_analise_ia.jpg',
    );
  }

  Future<void> nativeShare({required String text, Uint8List? imageBytes, String? filename}) async {
    if (imageBytes != null && imageBytes.isNotEmpty) {
      final xfile = XFile.fromData(
        imageBytes,
        mimeType: 'image/jpeg',
        name: filename ?? 'c200_snapshot.jpg',
      );
      await SharePlus.instance.share(
        ShareParams(files: [xfile], text: text),
      );
      return;
    }
    await SharePlus.instance.share(ShareParams(text: text));
  }

  static String _dateStr(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  List<CameraInfo> _buildDemoCameras() => const [
        CameraInfo(
          id: 'demo-1',
          name: 'Tapo C200 • Sala',
          ip: '192.168.15.113',
          mjpegUrl: '',
          mosaicUrl: '',
          snapshotUrl: '',
          streaming: true,
        ),
        CameraInfo(
          id: 'demo-2',
          name: 'Entrada Principal',
          ip: '192.168.15.114',
          mjpegUrl: '',
          mosaicUrl: '',
          snapshotUrl: '',
          streaming: true,
        ),
        CameraInfo(
          id: 'demo-3',
          name: 'Garagem',
          ip: '192.168.15.115',
          mjpegUrl: '',
          mosaicUrl: '',
          snapshotUrl: '',
          streaming: true,
        ),
        CameraInfo(
          id: 'demo-4',
          name: 'Quintal',
          ip: '192.168.15.116',
          mjpegUrl: '',
          mosaicUrl: '',
          snapshotUrl: '',
          streaming: true,
        ),
      ];

  List<PtzPreset> _buildDemoPresets() => const [
        PtzPreset(token: '1', name: 'Entrada'),
        PtzPreset(token: '2', name: 'Sala'),
        PtzPreset(token: '3', name: 'Janela'),
      ];

  List<TimelineItem> _buildDemoTimeline() {
    final now = DateTime.now();
    final items = <TimelineItem>[];
    final specs = [
      (0, 10, 'video', true),
      (0, 35, 'snapshot', false),
      (0, 95, 'video', false),
      (0, 180, 'video', true),
      (1, 60, 'video', true),
      (1, 140, 'snapshot', false),
      (1, 260, 'video', false),
      (2, 90, 'video', false),
      (2, 210, 'snapshot', true),
      (3, 120, 'video', false),
      (4, 150, 'video', true),
      (4, 300, 'snapshot', false),
    ];
    for (var i = 0; i < specs.length; i++) {
      final (daysAgo, minsAgo, type, hasAi) = specs[i];
      final ts = now.subtract(Duration(days: daysAgo, minutes: minsAgo));
      final id = 'demo_${type}_$i';
      items.add(
        TimelineItem(
          id: id,
          type: type,
          date: _dateStr(ts),
          timestamp: ts,
          filename: type == 'video' ? '${_dateStr(ts)}_${ts.hour}-${ts.minute}.mp4' : 'snap_$i.jpg',
          sizeBytes: type == 'video' ? 4_200_000 : 180_000,
          durationSeconds: type == 'video' ? 30 : null,
          mediaUrl: '',
          thumbUrl: '',
          isDemo: true,
          aiSummary: hasAi
              ? AiSummary(
                  id: id,
                  title: i.isEven ? 'Chegada na porta principal 🚪' : 'Pet descansando no sofá 🐾',
                  summary: i.isEven
                      ? 'Pessoa entrou pela porta principal carregando sacolas e acendeu a luz da sala.'
                      : 'Ambiente super tranquilo, luz natural constante e movimento suave do pet.',
                  alertLevel: i.isEven ? 'activity' : 'calm',
                  tags: i.isEven ? const ['entrada', 'pessoa', 'luz'] : const ['pet', 'tranquilo'],
                  events: const [
                    AiEvent(time: '00:03', icon: '⚡', description: 'Movimento detectado no centro.'),
                    AiEvent(time: '00:18', icon: '✅', description: 'Situação normalizada.'),
                  ],
                  generatedAt: ts,
                  provider: 'demo',
                )
              : null,
        ),
      );
    }
    return items;
  }
}
