class AiEvent {
  final String time;
  final String icon;
  final String description;

  const AiEvent({
    required this.time,
    required this.icon,
    required this.description,
  });

  factory AiEvent.fromJson(Map<String, dynamic> j) => AiEvent(
        time: (j['time'] ?? '00:00').toString(),
        icon: (j['icon'] ?? '✨').toString(),
        description: (j['description'] ?? '').toString(),
      );
}

class AiSummary {
  final String id;
  final String title;
  final String summary;
  final String alertLevel; // calm | activity | alert
  final List<String> tags;
  final List<AiEvent> events;
  final DateTime generatedAt;
  final String provider; // gemini | demo

  const AiSummary({
    required this.id,
    required this.title,
    required this.summary,
    required this.alertLevel,
    required this.tags,
    required this.events,
    required this.generatedAt,
    required this.provider,
  });

  factory AiSummary.fromJson(Map<String, dynamic> j) => AiSummary(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? 'Resumo IA').toString(),
        summary: (j['summary'] ?? '').toString(),
        alertLevel: (j['alertLevel'] ?? 'calm').toString(),
        tags: (j['tags'] as List? ?? const []).map((e) => e.toString()).toList(),
        events: (j['events'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(AiEvent.fromJson)
            .toList(),
        generatedAt:
            (DateTime.tryParse((j['generatedAt'] ?? '').toString()) ?? DateTime.now()).toLocal(),
        provider: (j['provider'] ?? 'demo').toString(),
      );
}

class TimelineItem {
  final String id;
  final String type; // video | snapshot
  final String date; // YYYY-MM-DD
  final DateTime timestamp;
  final String filename;
  final int sizeBytes;
  final int? durationSeconds;
  final String mediaUrl;
  final String thumbUrl;
  final AiSummary? aiSummary;
  final bool isDemo;

  const TimelineItem({
    required this.id,
    required this.type,
    required this.date,
    required this.timestamp,
    required this.filename,
    required this.sizeBytes,
    this.durationSeconds,
    required this.mediaUrl,
    required this.thumbUrl,
    this.aiSummary,
    this.isDemo = false,
  });

  bool get isVideo => type == 'video';

  TimelineItem copyWith({AiSummary? aiSummary}) => TimelineItem(
        id: id,
        type: type,
        date: date,
        timestamp: timestamp,
        filename: filename,
        sizeBytes: sizeBytes,
        durationSeconds: durationSeconds,
        mediaUrl: mediaUrl,
        thumbUrl: thumbUrl,
        aiSummary: aiSummary ?? this.aiSummary,
        isDemo: isDemo,
      );

  factory TimelineItem.fromJson(Map<String, dynamic> j) => TimelineItem(
        id: (j['id'] ?? '').toString(),
        type: (j['type'] ?? 'video').toString(),
        date: (j['date'] ?? '').toString(),
        timestamp:
            (DateTime.tryParse((j['timestamp'] ?? '').toString()) ?? DateTime.now()).toLocal(),
        filename: (j['filename'] ?? '').toString(),
        sizeBytes: (j['sizeBytes'] as num? ?? 0).toInt(),
        durationSeconds: (j['durationSeconds'] as num?)?.toInt(),
        mediaUrl: (j['mediaUrl'] ?? '').toString(),
        thumbUrl: (j['thumbUrl'] ?? '').toString(),
        aiSummary: j['aiSummary'] is Map<String, dynamic>
            ? AiSummary.fromJson(j['aiSummary'] as Map<String, dynamic>)
            : null,
      );
}

class CameraInfo {
  final String id;
  final String name;
  final String ip;
  final int rtspPort;
  final int onvifPort;
  final String streamPath;
  final String mjpegUrl;
  final String mosaicUrl;
  final String snapshotUrl;
  final bool streaming;

  const CameraInfo({
    required this.id,
    required this.name,
    required this.ip,
    this.rtspPort = 554,
    this.onvifPort = 2020,
    this.streamPath = 'stream2',
    required this.mjpegUrl,
    required this.mosaicUrl,
    required this.snapshotUrl,
    this.streaming = false,
  });

  factory CameraInfo.fromJson(Map<String, dynamic> j) {
    final id = (j['id'] ?? 'cam-1').toString();
    final stream = j['stream'] as Map<String, dynamic>? ?? const {};
    return CameraInfo(
      id: id,
      name: (j['name'] ?? 'Tapo C200').toString(),
      ip: (j['ip'] ?? '192.168.15.113').toString(),
      rtspPort: (j['rtspPort'] as num? ?? 554).toInt(),
      onvifPort: (j['onvifPort'] as num? ?? 2020).toInt(),
      streamPath: (j['streamPath'] ?? 'stream2').toString(),
      mjpegUrl: (j['mjpegUrl'] ?? '/api/cameras/$id/mjpeg').toString(),
      mosaicUrl: (j['mosaicUrl'] ?? '/api/cameras/$id/mjpeg?quality=mosaic').toString(),
      snapshotUrl: (j['snapshotUrl'] ?? '/api/cameras/$id/snapshot').toString(),
      streaming: stream['streaming'] == true,
    );
  }
}

class PtzPreset {
  final String token;
  final String name;

  const PtzPreset({required this.token, required this.name});

  factory PtzPreset.fromJson(Map<String, dynamic> j) => PtzPreset(
        token: (j['token'] ?? '').toString(),
        name: (j['name'] ?? 'Ponto').toString(),
      );
}

class HubStatus {
  final bool online;
  final bool demoMode;
  final String cameraName;
  final String cameraIp;
  final String lanIp;
  final bool recording;
  final int totalBytes;
  final int maxBytes;
  final int videoCount;
  final int snapshotCount;
  final String aiProvider;
  final String aiModel;
  final int speakerVolume;
  final bool alarmArmed;
  final String alarmSound; // siren | dog | voice
  final bool privacyMode;
  final bool patrolEnabled;
  final bool soundDetectionEnabled;
  final bool soundDetected;

  const HubStatus({
    required this.online,
    required this.demoMode,
    required this.cameraName,
    required this.cameraIp,
    required this.lanIp,
    required this.recording,
    required this.totalBytes,
    required this.maxBytes,
    required this.videoCount,
    required this.snapshotCount,
    required this.aiProvider,
    required this.aiModel,
    this.speakerVolume = 100,
    this.alarmArmed = false,
    this.alarmSound = 'siren',
    this.privacyMode = false,
    this.patrolEnabled = false,
    this.soundDetectionEnabled = false,
    this.soundDetected = false,
  });

  factory HubStatus.demo() => const HubStatus(
        online: false,
        demoMode: true,
        cameraName: 'Tapo C200 (Demo)',
        cameraIp: '192.168.15.113',
        lanIp: '192.168.15.14',
        recording: true,
        totalBytes: 420 * 1024 * 1024,
        maxBytes: 10 * 1024 * 1024 * 1024,
        videoCount: 12,
        snapshotCount: 6,
        aiProvider: 'demo',
        aiModel: 'gemini-2.5-flash',
      );

  factory HubStatus.fromJson(Map<String, dynamic> j) {
    final cam = j['camera'] as Map<String, dynamic>? ?? const {};
    final storage = j['storage'] as Map<String, dynamic>? ?? const {};
    final ai = j['ai'] as Map<String, dynamic>? ?? const {};
    final audio = j['audio'] as Map<String, dynamic>? ?? const {};
    final alarm = j['alarm'] as Map<String, dynamic>? ?? const {};
    final smart = j['smart'] as Map<String, dynamic>? ?? const {};
    final soundDetect = smart['soundDetection'] as Map<String, dynamic>? ?? const {};
    return HubStatus(
      online: j['ok'] == true,
      demoMode: false,
      cameraName: (cam['name'] ?? 'Tapo C200').toString(),
      cameraIp: (cam['ip'] ?? '192.168.15.113').toString(),
      lanIp: (j['lanIp'] ?? '192.168.15.14').toString(),
      recording: storage['recording'] == true,
      totalBytes: (storage['totalBytes'] as num? ?? 0).toInt(),
      maxBytes: (storage['maxBytes'] as num? ?? 1).toInt(),
      videoCount: (storage['videoCount'] as num? ?? 0).toInt(),
      snapshotCount: (storage['snapshotCount'] as num? ?? 0).toInt(),
      aiProvider: (ai['provider'] ?? 'demo').toString(),
      aiModel: (ai['model'] ?? 'gemini-2.5-flash').toString(),
      speakerVolume: (audio['speakerVolume'] as num? ?? 100).toInt(),
      alarmArmed: alarm['armed'] == true,
      alarmSound: (alarm['sound'] ?? 'siren').toString(),
      privacyMode: smart['privacyMode'] == true,
      patrolEnabled: smart['patrolEnabled'] == true,
      soundDetectionEnabled: soundDetect['enabled'] == true,
      soundDetected: soundDetect['soundDetected'] == true,
    );
  }
}

class DailyDiary {
  final String date;
  final String cameraName;
  final int totalEvents;
  final int videos;
  final int snapshots;
  final String peakHourLabel;
  final List<String> aiHighlights;

  const DailyDiary({
    required this.date,
    required this.cameraName,
    required this.totalEvents,
    required this.videos,
    required this.snapshots,
    required this.peakHourLabel,
    required this.aiHighlights,
  });

  factory DailyDiary.fromJson(Map<String, dynamic> j) => DailyDiary(
        date: (j['date'] ?? '').toString(),
        cameraName: (j['cameraName'] ?? 'Tapo C200').toString(),
        totalEvents: (j['totalEvents'] as num? ?? 0).toInt(),
        videos: (j['videos'] as num? ?? 0).toInt(),
        snapshots: (j['snapshots'] as num? ?? 0).toInt(),
        peakHourLabel: (j['peakHourLabel'] ?? '--').toString(),
        aiHighlights: (j['aiHighlights'] as List? ?? const []).map((e) => e.toString()).toList(),
      );
}

class StorageDestination {
  final String mode; // local | gdrive | onedrive | network
  final String label;
  final String path;
  final bool detected;

  const StorageDestination({
    required this.mode,
    required this.label,
    required this.path,
    required this.detected,
  });

  factory StorageDestination.fromJson(Map<String, dynamic> j) => StorageDestination(
        mode: (j['mode'] ?? 'local').toString(),
        label: (j['label'] ?? 'Pasta').toString(),
        path: (j['path'] ?? '').toString(),
        detected: j['detected'] == true,
      );
}

class HubSettingsModel {
  String cameraName;
  String cameraIp;
  String streamPath;
  bool recordingEnabled;
  String recordingMode; // motion | continuous
  String motionSensitivity; // low | medium | high
  int segmentSeconds;
  int retentionDays;
  int maxStorageGb;
  String storageMode; // local | gdrive | onedrive | network
  String storagePath;
  String geminiModel;
  String whatsappDefaultNumber;
  String smtpHost;
  int smtpPort;
  String smtpUser;
  String emailDefaultTo;
  bool hasCameraCreds;
  bool hasTapoCloudPass;
  bool hasGeminiKey;
  bool hasSmtpPass;
  String lanIp;

  HubSettingsModel({
    this.cameraName = 'Tapo C200',
    this.cameraIp = '192.168.15.113',
    this.streamPath = 'stream2',
    this.recordingEnabled = true,
    this.recordingMode = 'motion',
    this.motionSensitivity = 'medium',
    this.segmentSeconds = 30,
    this.retentionDays = 15,
    this.maxStorageGb = 100,
    this.storageMode = 'network',
    this.storagePath = '/Volumes/SentomaruDados',
    this.geminiModel = 'gemini-2.5-flash',
    this.whatsappDefaultNumber = '',
    this.smtpHost = 'smtp.gmail.com',
    this.smtpPort = 587,
    this.smtpUser = '',
    this.emailDefaultTo = '',
    this.hasCameraCreds = true,
    this.hasTapoCloudPass = false,
    this.hasGeminiKey = false,
    this.hasSmtpPass = false,
    this.lanIp = '192.168.15.14',
  });

  factory HubSettingsModel.fromJson(Map<String, dynamic> j) => HubSettingsModel(
        cameraName: (j['cameraName'] ?? 'Tapo C200').toString(),
        cameraIp: (j['cameraIp'] ?? '192.168.15.113').toString(),
        streamPath: (j['streamPath'] ?? 'stream2').toString(),
        recordingEnabled: j['recordingEnabled'] != false,
        recordingMode: (j['recordingMode'] ?? 'motion').toString(),
        motionSensitivity: (j['motionSensitivity'] ?? 'medium').toString(),
        segmentSeconds: (j['segmentSeconds'] as num? ?? 30).toInt(),
        retentionDays: (j['retentionDays'] as num? ?? 7).toInt(),
        maxStorageGb: (j['maxStorageGb'] as num? ?? 10).toInt(),
        storageMode: (j['storageMode'] ?? 'local').toString(),
        storagePath: (j['storagePath'] ?? '').toString(),
        geminiModel: (j['geminiModel'] ?? 'gemini-2.5-flash').toString(),
        whatsappDefaultNumber: (j['whatsappDefaultNumber'] ?? '').toString(),
        smtpHost: (j['smtpHost'] ?? 'smtp.gmail.com').toString(),
        smtpPort: (j['smtpPort'] as num? ?? 587).toInt(),
        smtpUser: (j['smtpUser'] ?? '').toString(),
        emailDefaultTo: (j['emailDefaultTo'] ?? '').toString(),
        hasCameraCreds: j['hasCameraCreds'] == true,
        hasTapoCloudPass: j['hasTapoCloudPass'] == true,
        hasGeminiKey: j['hasGeminiKey'] == true,
        hasSmtpPass: j['hasSmtpPass'] == true,
        lanIp: (j['lanIp'] ?? '192.168.15.14').toString(),
      );
}
