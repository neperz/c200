import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';
import '../l10n/app_i18n.dart';
import '../services/hub_api.dart';
import '../theme/app_theme.dart';
import '../widgets/mjpeg_viewer.dart';

class LiveScreen extends StatefulWidget {
  final HubApi api;
  final AppPrefs prefs;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenAi;

  const LiveScreen({
    super.key,
    required this.api,
    required this.prefs,
    required this.onOpenSettings,
    required this.onOpenAi,
  });

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  bool _shutterFlash = false;
  bool _busySnapshot = false;
  bool _busyAiNow = false;
  bool _isRecordingVoice = false;
  bool _sendingVoice = false;
  bool _sirenRunning = false;
  bool _listeningAudio = false;
  double? _localVol;
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _liveAudioPlayer = AudioPlayer();
  Offset _demoPanTilt = Offset.zero;
  String? _ptzFeedback;
  Offset? _dragStart;
  bool _dragTriggered = false;

  @override
  void dispose() {
    _recorder.dispose();
    _liveAudioPlayer.dispose();
    super.dispose();
  }

  Future<void> _toggleLiveAudio() async {
    HapticFeedback.selectionClick();
    if (_listeningAudio) {
      await _liveAudioPlayer.stop();
      if (mounted) setState(() => _listeningAudio = false);
      return;
    }
    if (widget.api.isDemoMode) {
      setState(() => _listeningAudio = true);
      return;
    }
    try {
      await _liveAudioPlayer.play(UrlSource(widget.api.liveAudioUrl));
      if (mounted) setState(() => _listeningAudio = true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Áudio: $e')));
      }
    }
  }

  Future<void> _startVoiceTalk() async {
    if (_sendingVoice || _isRecordingVoice) return;
    try {
      final hasPerm = await _recorder.hasPermission();
      if (!hasPerm) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Permita o acesso ao microfone em Ajustes do celular.')),
          );
        }
        return;
      }
      HapticFeedback.heavyImpact();
      String outPath = '';
      if (!kIsWeb) {
        final dir = await getTemporaryDirectory();
        outPath = '${dir.path}/c200_talk_${DateTime.now().millisecondsSinceEpoch}.wav';
      }
      await _recorder.start(
        RecordConfig(
          encoder: kIsWeb ? AudioEncoder.opus : AudioEncoder.wav,
          sampleRate: kIsWeb ? 16000 : 16000,
          numChannels: 1,
        ),
        path: outPath,
      );
      if (mounted) setState(() => _isRecordingVoice = true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Microfone: $e')),
        );
      }
    }
  }

  Future<void> _stopAndSendVoiceTalk() async {
    if (!_isRecordingVoice) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _isRecordingVoice = false;
      _sendingVoice = true;
    });
    try {
      final path = await _recorder.stop();
      if (path == null || path.isEmpty) {
        throw Exception('Nenhum áudio gravado pelo microfone.');
      }
      Uint8List bytes;
      if (kIsWeb) {
        final resp = await http.get(Uri.parse(path));
        bytes = resp.bodyBytes;
      } else {
        bytes = await XFile(path).readAsBytes();
      }
      if (bytes.length < 200) {
        throw Exception('Áudio muito curto (${bytes.length} bytes).');
      }
      await widget.api.sendTalkAudio(bytes, ext: kIsWeb ? 'webm' : 'wav');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('🔊 Áudio reproduzido no alto-falante da câmera!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$e'.replaceFirst('Exception: ', '')),
            action: SnackBarAction(
              label: 'Ajustes',
              textColor: AppTheme.cyan,
              onPressed: widget.onOpenSettings,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingVoice = false);
    }
  }

  Future<void> _speakTts(String text) async {
    if (_sendingVoice || text.trim().isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() => _sendingVoice = true);
    try {
      await widget.api.sendTalkTts(text.trim());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('🔊 Falado na câmera: "$text"')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$e'.replaceFirst('Exception: ', '')),
            action: SnackBarAction(
              label: 'Ajustes',
              textColor: AppTheme.cyan,
              onPressed: widget.onOpenSettings,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingVoice = false);
    }
  }

  Future<void> _openCustomTtsDialog() async {
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('Falar texto na câmera'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Digite o que a câmera deve falar...'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Falar 🔊'),
          ),
        ],
      ),
    );
    if (text != null && text.isNotEmpty) {
      await _speakTts(text);
    }
  }

  Future<void> _move(double pan, double tilt, String label, {int durationMs = 420}) async {
    HapticFeedback.lightImpact();
    setState(() {
      _ptzFeedback = label;
      _demoPanTilt = Offset(
        (_demoPanTilt.dx + pan * 0.4).clamp(-1.0, 1.0),
        (_demoPanTilt.dy + tilt * 0.4).clamp(-1.0, 1.0),
      );
    });
    try {
      await widget.api.movePtz(pan, tilt, durationMs: durationMs);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Movimento: $e')));
      }
    }
    if (durationMs > 0) {
      Future<void>.delayed(const Duration(milliseconds: 900), () {
        if (mounted && _ptzFeedback == label) {
          setState(() => _ptzFeedback = null);
        }
      });
    }
  }

  Future<void> _stopMove() async {
    try {
      await widget.api.stopPtz();
    } catch (_) {}
    if (mounted) setState(() => _ptzFeedback = null);
  }

  Future<void> _home() async {
    HapticFeedback.mediumImpact();
    setState(() {
      _ptzFeedback = 'Centralizando...';
      _demoPanTilt = Offset.zero;
    });
    try {
      await widget.api.gotoHome();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Centro: $e')));
      }
    }
    Future<void>.delayed(const Duration(seconds: 1), () {
      if (mounted) setState(() => _ptzFeedback = null);
    });
  }

  void _onVideoPanStart(DragStartDetails d) {
    _dragStart = d.localPosition;
    _dragTriggered = false;
  }

  void _onVideoPanUpdate(DragUpdateDetails d) {
    if (_dragStart == null || _dragTriggered) return;
    final delta = d.localPosition - _dragStart!;
    if (delta.distance < 34) return;
    _dragTriggered = true;
    if (delta.dx.abs() > delta.dy.abs()) {
      if (delta.dx > 0) {
        _move(0.75, 0, 'Girando Direita →');
      } else {
        _move(-0.75, 0, 'Girando Esquerda ←');
      }
    } else {
      if (delta.dy < 0) {
        _move(0, 0.75, 'Subindo ↑');
      } else {
        _move(0, -0.75, 'Descendo ↓');
      }
    }
  }

  Future<void> _takeSnapshot() async {
    if (_busySnapshot) return;
    HapticFeedback.heavyImpact();
    setState(() {
      _busySnapshot = true;
      _shutterFlash = true;
    });
    Future<void>.delayed(const Duration(milliseconds: 180), () {
      if (mounted) setState(() => _shutterFlash = false);
    });

    try {
      final item = await widget.api.captureSnapshot();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(item != null ? '📸 Foto salva na Linha do Tempo!' : 'Não foi possível tirar a foto.'),
          action: item != null
              ? SnackBarAction(
                  label: 'Enviar',
                  textColor: AppTheme.cyan,
                  onPressed: () => _openQuickShareSheet(itemId: item.id, mediaUrl: item.mediaUrl),
                )
              : null,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erro: $e')));
      }
    } finally {
      if (mounted) setState(() => _busySnapshot = false);
    }
  }

  Future<void> _summarizeLiveNow() async {
    if (_busyAiNow) return;
    HapticFeedback.mediumImpact();
    setState(() => _busyAiNow = true);
    try {
      final snap = await widget.api.captureSnapshot();
      if (snap == null) return;
      final summary = await widget.api.summarizeItem(snap.id);
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppTheme.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          title: Row(
            children: [
              const Icon(Icons.auto_awesome_rounded, color: AppTheme.violet),
              const SizedBox(width: 8),
              Expanded(child: Text(summary.title, style: const TextStyle(fontSize: 16))),
            ],
          ),
          content: Text(summary.summary, style: const TextStyle(height: 1.45)),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                widget.api.shareViaWhatsApp(text: '✨ ${summary.title}\n${summary.summary}');
              },
              child: const Text('WhatsApp', style: TextStyle(color: AppTheme.mint)),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                widget.onOpenAi();
              },
              child: const Text('Ver na aba IA'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('IA: $e')));
      }
    } finally {
      if (mounted) setState(() => _busyAiNow = false);
    }
  }

  void _openFullscreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullscreenLivePage(
          api: widget.api,
          onMove: (pan, tilt, label) => _move(pan, tilt, label),
          onSnapshot: _takeSnapshot,
        ),
      ),
    );
  }

  Future<void> _openQuickShareSheet({String? itemId, String? mediaUrl}) async {
    final cam = widget.api.status.cameraName;
    final now = TimeOfDay.now().format(context);
    final defaultMsg = '📸 Foto ao vivo da câmera $cam às $now.';

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Enviar foto agora',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _ShareTile(
                      icon: Icons.chat_rounded,
                      label: 'WhatsApp',
                      color: AppTheme.mint,
                      onTap: () async {
                        Navigator.pop(ctx);
                        await widget.api.shareViaWhatsApp(text: defaultMsg);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ShareTile(
                      icon: Icons.mail_rounded,
                      label: 'E-mail',
                      color: AppTheme.violet,
                      onTap: () async {
                        Navigator.pop(ctx);
                        try {
                          await widget.api.shareViaEmail(
                            subject: '[$cam] Foto $now',
                            message: defaultMsg,
                            itemId: itemId,
                            attachLiveSnapshot: itemId == null,
                          );
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('✉️ E-mail pronto para envio!')),
                            );
                          }
                        } catch (e) {
                          if (mounted) {
                            ScaffoldMessenger.of(context)
                                .showSnackBar(SnackBar(content: Text('E-mail: $e')));
                          }
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ShareTile(
                      icon: Icons.ios_share_rounded,
                      label: 'Mais apps',
                      color: AppTheme.cyan,
                      onTap: () async {
                        Navigator.pop(ctx);
                        final bytes = await widget.api.fetchSnapshotBytes(relativeUrl: mediaUrl);
                        await widget.api.nativeShare(text: defaultMsg, imageBytes: bytes);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _addPresetDialog() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('Salvar posição da câmera'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Ex: Porta, Sofá, Varanda...'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      await widget.api.savePreset(name);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('⭐ "$name" salva!')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.prefs.t;
    final status = widget.api.status;
    final isDemo = widget.api.isDemoMode;
    final usedMb = (status.totalBytes / (1024 * 1024)).toStringAsFixed(0);
    final maxGb = (status.maxBytes / (1024 * 1024 * 1024)).clamp(1, 999).toStringAsFixed(0);

    return RefreshIndicator(
      color: AppTheme.cyan,
      onRefresh: widget.api.refreshAll,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
        children: [
          if (widget.api.cameras.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: widget.api.cameras
                      .map(
                        (cam) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(cam.name),
                            selected: cam.id == widget.api.activeCameraId,
                            selectedColor: AppTheme.cyan.withValues(alpha: 0.22),
                            backgroundColor: AppTheme.surface,
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                              color: cam.id == widget.api.activeCameraId
                                  ? AppTheme.cyan
                                  : AppTheme.textPrimary,
                            ),
                            onSelected: (_) => widget.api.selectCamera(cam.id),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ),
          if (isDemo)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.amber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.amber.withValues(alpha: 0.4)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.auto_awesome_rounded, color: AppTheme.amber, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      t('demo_banner'),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                  TextButton(
                    onPressed: widget.onOpenSettings,
                    child: Text(t('tab_settings'), style: const TextStyle(color: AppTheme.amber)),
                  ),
                ],
              ),
            ),

          // Live Video Cinema Frame with Swipe-to-Pan & Fullscreen
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: GestureDetector(
                onPanStart: _onVideoPanStart,
                onPanUpdate: _onVideoPanUpdate,
                onDoubleTap: _openFullscreen,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MjpegViewer(
                      streamUrl: widget.api.liveMjpegUrl,
                      snapshotUrl: widget.api.liveSnapshotUrl,
                      isDemoMode: isDemo,
                      demoPanTilt: _demoPanTilt,
                    ),
                    if (status.privacyMode)
                      Container(
                        color: const Color(0xEE080C18),
                        alignment: Alignment.center,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.visibility_off_rounded, size: 42, color: AppTheme.violet),
                            const SizedBox(height: 8),
                            Text(
                              t('privacy_active'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              t('privacy_sub'),
                              style: const TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                            const SizedBox(height: 10),
                            FilledButton.tonal(
                              onPressed: () => widget.api.setPrivacyMode(false),
                              child: Text(t('privacy_disable')),
                            ),
                          ],
                        ),
                      ),
                    IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: _shutterFlash ? 0.85 : 0.0,
                        duration: const Duration(milliseconds: 160),
                        child: Container(color: Colors.white),
                      ),
                    ),
                    // Top HUD
                    Positioned(
                      top: 10,
                      left: 10,
                      right: 10,
                      child: Row(
                        children: [
                          _HudPill(
                            color: isDemo ? AppTheme.violet : AppTheme.coral,
                            icon: Icons.fiber_manual_record_rounded,
                            label: isDemo ? t('demo_badge') : t('live_badge'),
                          ),
                          const SizedBox(width: 6),
                          if (status.recording)
                            const _HudPill(
                              color: AppTheme.mint,
                              icon: Icons.sd_storage_rounded,
                              label: 'REC',
                            ),
                          if (status.alarmArmed) ...[
                            const SizedBox(width: 6),
                            _HudPill(
                              color: AppTheme.coral,
                              icon: Icons.shield_rounded,
                              label: t('siren_badge'),
                            ),
                          ],
                          const Spacer(),
                          if (_ptzFeedback != null)
                            _HudPill(
                              color: AppTheme.cyan,
                              icon: Icons.open_with_rounded,
                              label: _ptzFeedback!,
                            ),
                        ],
                      ),
                    ),
                    // Bottom HUD: swipe hint + fullscreen button
                    Positioned(
                      bottom: 10,
                      left: 10,
                      right: 10,
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.swipe_rounded, size: 13, color: Colors.white70),
                                const SizedBox(width: 5),
                                Text(
                                  t('swipe_hint'),
                                  style: const TextStyle(fontSize: 11, color: Colors.white70),
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          Material(
                            color: _listeningAudio ? AppTheme.mint.withValues(alpha: 0.85) : Colors.black54,
                            borderRadius: BorderRadius.circular(10),
                            child: InkWell(
                              onTap: _toggleLiveAudio,
                              borderRadius: BorderRadius.circular(10),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _listeningAudio ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                                      size: 16,
                                      color: _listeningAudio ? Colors.black : Colors.white,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      _listeningAudio ? t('listen_on') : t('listen_off'),
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: _listeningAudio ? Colors.black : Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Material(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(10),
                            child: InkWell(
                              onTap: _openFullscreen,
                              borderRadius: BorderRadius.circular(10),
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(Icons.fullscreen_rounded, size: 20, color: Colors.white),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(height: 14),

          // Big, Friendly 4-Button Dock
          Row(
            children: [
              Expanded(
                child: _DockButton(
                  icon: Icons.camera_alt_rounded,
                  label: t('btn_photo'),
                  color: AppTheme.cyan,
                  filled: true,
                  busy: _busySnapshot,
                  onTap: _takeSnapshot,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _DockButton(
                  icon: Icons.auto_awesome_rounded,
                  label: t('btn_summarize'),
                  color: AppTheme.violet,
                  busy: _busyAiNow,
                  onTap: _summarizeLiveNow,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _DockButton(
                  icon: status.recording ? Icons.stop_circle_rounded : Icons.fiber_manual_record_rounded,
                  label: status.recording ? t('btn_recording') : t('btn_record'),
                  color: AppTheme.coral,
                  active: status.recording,
                  onTap: () => widget.api.toggleRecording(!status.recording),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _DockButton(
                  icon: Icons.send_rounded,
                  label: t('btn_send'),
                  color: AppTheme.mint,
                  onTap: () => _openQuickShareSheet(),
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          // Talk to Camera (Push-to-Talk + Quick Voice Phrases)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _isRecordingVoice ? Icons.mic_rounded : Icons.record_voice_over_rounded,
                        color: _isRecordingVoice ? AppTheme.coral : AppTheme.cyan,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        t('talk_title'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _sendingVoice ? null : _openCustomTtsDialog,
                        icon: const Icon(Icons.keyboard_voice_rounded, size: 16),
                        label: Text(t('talk_type')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: _sendingVoice
                          ? null
                          : () {
                              if (_isRecordingVoice) {
                                _stopAndSendVoiceTalk();
                              } else {
                                _startVoiceTalk();
                              }
                            },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          color: _isRecordingVoice
                              ? AppTheme.coral.withValues(alpha: 0.24)
                              : AppTheme.cyan.withValues(alpha: 0.14),
                          border: Border.all(
                            color: _isRecordingVoice ? AppTheme.coral : AppTheme.cyan,
                            width: 1.5,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (_sendingVoice)
                              const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyan),
                              )
                            else
                              Icon(
                                _isRecordingVoice ? Icons.stop_circle_rounded : Icons.mic_rounded,
                                color: _isRecordingVoice ? AppTheme.coral : AppTheme.cyan,
                              ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                _sendingVoice
                                    ? t('talk_sending')
                                    : _isRecordingVoice
                                        ? t('talk_recording')
                                        : t('talk_hold'),
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13.5,
                                  color: _isRecordingVoice
                                      ? AppTheme.coral
                                      : AppTheme.primaryText(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final fun in [
                        ('dog', t('sound_dog')),
                        ('whistle', t('sound_whistle')),
                        ('chime', t('sound_chime')),
                      ])
                        ActionChip(
                          label: Text(fun.$2, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                          backgroundColor: AppTheme.violet.withValues(alpha: 0.16),
                          side: BorderSide(color: AppTheme.violet.withValues(alpha: 0.4)),
                          onPressed: _sendingVoice
                              ? null
                              : () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  setState(() => _sendingVoice = true);
                                  try {
                                    await widget.api.triggerSiren(sound: fun.$1);
                                    if (mounted) {
                                      messenger.showSnackBar(SnackBar(content: Text('🔊 ${fun.$2}!')));
                                    }
                                  } catch (e) {
                                    if (mounted) {
                                      messenger.showSnackBar(SnackBar(content: Text('$e')));
                                    }
                                  } finally {
                                    if (mounted) setState(() => _sendingVoice = false);
                                  }
                                },
                        ),
                      for (final phrase in [t('talk_p1'), t('talk_p2'), t('talk_p3')])
                        ActionChip(
                          avatar: const Icon(Icons.volume_up_rounded, size: 15, color: AppTheme.mint),
                          label: Text(phrase, style: const TextStyle(fontSize: 11.5)),
                          backgroundColor: AppTheme.highSurface(context),
                          side: BorderSide(color: AppTheme.borderSubtle(context)),
                          onPressed: _sendingVoice ? null : () => _speakTts(phrase),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Speaker Volume Slider (20% - 250%)
                  Row(
                    children: [
                      const Icon(Icons.volume_down_rounded, size: 18, color: AppTheme.cyan),
                      const SizedBox(width: 6),
                      Text(
                        '${t('speaker_volume')}: ${(_localVol ?? status.speakerVolume.toDouble()).round()}%',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.mutedText(context),
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: (_localVol ?? status.speakerVolume.toDouble()).clamp(20, 250),
                    min: 20,
                    max: 250,
                    divisions: 23,
                    activeColor: AppTheme.cyan,
                    onChanged: (v) => setState(() => _localVol = v),
                    onChangeEnd: (v) async {
                      await widget.api.setSpeakerVolume(v.round());
                      if (mounted) setState(() => _localVol = null);
                    },
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Alarm Mode & Siren Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.shield_rounded,
                        color: status.alarmArmed ? AppTheme.coral : AppTheme.amber,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t('alarm_title'),
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                            ),
                            Text(
                              t('alarm_sub'),
                              style: TextStyle(fontSize: 11.5, color: AppTheme.mutedText(context)),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: status.alarmArmed,
                        activeThumbColor: AppTheme.coral,
                        onChanged: (v) {
                          HapticFeedback.mediumImpact();
                          widget.api.setAlarmArmed(v);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Alarm sound selector: Siren / Guard Dog / Voice
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final opt in [
                        ('siren', t('alarm_siren')),
                        ('dog', t('alarm_dog')),
                        ('voice', t('alarm_voice')),
                      ])
                        ChoiceChip(
                          label: Text(opt.$2, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                          selected: status.alarmSound == opt.$1,
                          onSelected: (_) => widget.api.setAlarmSound(opt.$1),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.coral,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: _sirenRunning
                              ? null
                              : () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  HapticFeedback.heavyImpact();
                                  setState(() => _sirenRunning = true);
                                  try {
                                    await widget.api.triggerSiren(durationSeconds: 5);
                                    if (mounted) {
                                      messenger.showSnackBar(
                                        const SnackBar(content: Text('🚨 Sirene acionada na câmera!')),
                                      );
                                    }
                                  } catch (e) {
                                    if (mounted) {
                                      messenger.showSnackBar(
                                        SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))),
                                      );
                                    }
                                  } finally {
                                    if (mounted) setState(() => _sirenRunning = false);
                                  }
                                },
                          icon: _sirenRunning
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.campaign_rounded),
                          label: Text(t('siren_trigger')),
                        ),
                      ),
                      if (_sirenRunning) ...[
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: () async {
                            await widget.api.stopSiren();
                            if (mounted) setState(() => _sirenRunning = false);
                          },
                          icon: const Icon(Icons.stop_rounded, color: AppTheme.coral),
                          label: Text(t('siren_stop')),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Ergonomic PTZ Pad + Presets Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.control_camera_rounded, color: AppTheme.cyan, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        t('ptz_title'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _home,
                        icon: const Icon(Icons.home_rounded, size: 17),
                        label: Text(t('ptz_center')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: SizedBox(
                      width: 214,
                      height: 214,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            width: 200,
                            height: 200,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                colors: [
                                  AppTheme.cyan.withValues(alpha: 0.14),
                                  AppTheme.surfaceHigh,
                                ],
                              ),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                            ),
                          ),
                          Positioned(
                            top: 10,
                            child: _PtzHoldBtn(
                              icon: Icons.keyboard_arrow_up_rounded,
                              onTap: () => _move(0, 0.7, 'Subindo ↑'),
                              onHoldStart: () => _move(0, 0.6, 'Subindo ↑', durationMs: 0),
                              onHoldEnd: _stopMove,
                            ),
                          ),
                          Positioned(
                            bottom: 10,
                            child: _PtzHoldBtn(
                              icon: Icons.keyboard_arrow_down_rounded,
                              onTap: () => _move(0, -0.7, 'Descendo ↓'),
                              onHoldStart: () => _move(0, -0.6, 'Descendo ↓', durationMs: 0),
                              onHoldEnd: _stopMove,
                            ),
                          ),
                          Positioned(
                            left: 10,
                            child: _PtzHoldBtn(
                              icon: Icons.keyboard_arrow_left_rounded,
                              onTap: () => _move(-0.7, 0, 'Esquerda ←'),
                              onHoldStart: () => _move(-0.6, 0, 'Esquerda ←', durationMs: 0),
                              onHoldEnd: _stopMove,
                            ),
                          ),
                          Positioned(
                            right: 10,
                            child: _PtzHoldBtn(
                              icon: Icons.keyboard_arrow_right_rounded,
                              onTap: () => _move(0.7, 0, 'Direita →'),
                              onHoldStart: () => _move(0.6, 0, 'Direita →', durationMs: 0),
                              onHoldEnd: _stopMove,
                            ),
                          ),
                          InkWell(
                            onTap: _home,
                            borderRadius: BorderRadius.circular(99),
                            child: Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppTheme.cyan.withValues(alpha: 0.2),
                                border: Border.all(color: AppTheme.cyan, width: 1.5),
                              ),
                              child: const Icon(Icons.my_location_rounded, color: AppTheme.cyan),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Text(
                        'Posições rápidas',
                        style: TextStyle(fontSize: 13, color: AppTheme.textMuted, fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _addPresetDialog,
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('Salvar atual'),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: widget.api.presets.isEmpty
                        ? [
                            const Text(
                              'Mova a câmera e toque em "Salvar atual" para criar atalhos.',
                              style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                            )
                          ]
                        : widget.api.presets
                            .map(
                              (p) => ActionChip(
                                avatar: const Icon(Icons.place_rounded, size: 16, color: AppTheme.violet),
                                label: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                backgroundColor: AppTheme.surfaceHigh,
                                side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                                onPressed: () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  HapticFeedback.selectionClick();
                                  await widget.api.gotoPreset(p.token);
                                  if (mounted) {
                                    messenger.showSnackBar(
                                      SnackBar(content: Text('🎯 Indo para "${p.name}"')),
                                    );
                                  }
                                },
                              ),
                            )
                            .toList(),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Compact Smart Modes Bar (Patrol, Sound Detect, Privacy)
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.sensors_rounded, color: AppTheme.cyan, size: 19),
                      const SizedBox(width: 8),
                      Text(
                        t('smart_modes'),
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilterChip(
                        avatar: const Icon(Icons.autorenew_rounded, size: 16),
                        label: Text(t('patrol')),
                        selected: status.patrolEnabled,
                        selectedColor: AppTheme.cyan.withValues(alpha: 0.22),
                        onSelected: (v) {
                          HapticFeedback.selectionClick();
                          widget.api.setPatrolEnabled(v);
                        },
                      ),
                      FilterChip(
                        avatar: const Icon(Icons.hearing_rounded, size: 16),
                        label: Text(t('sound_detect')),
                        selected: status.soundDetectionEnabled,
                        selectedColor: AppTheme.amber.withValues(alpha: 0.24),
                        onSelected: (v) {
                          HapticFeedback.selectionClick();
                          widget.api.setSoundDetectionEnabled(v);
                        },
                      ),
                      FilterChip(
                        avatar: const Icon(Icons.visibility_off_rounded, size: 16),
                        label: Text(t('privacy_mode')),
                        selected: status.privacyMode,
                        selectedColor: AppTheme.violet.withValues(alpha: 0.25),
                        onSelected: (v) {
                          HapticFeedback.mediumImpact();
                          widget.api.setPrivacyMode(v);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Compact Storage + AI Cards
          Row(
            children: [
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.cloud_done_rounded, size: 17, color: AppTheme.mint),
                            SizedBox(width: 6),
                            Text('Espaço', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '$usedMb MB / $maxGb GB',
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '${status.videoCount} vídeos • ${status.snapshotCount} fotos',
                          style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Card(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(22),
                    onTap: widget.onOpenAi,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.auto_awesome_rounded, size: 17, color: AppTheme.violet),
                              SizedBox(width: 6),
                              Text('Resumo IA', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            status.aiProvider == 'gemini' ? 'Gemini Ativo ✨' : 'Modo Demo',
                            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                          ),
                          const Text(
                            'Toque para ver resumos',
                            style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FullscreenLivePage extends StatelessWidget {
  final HubApi api;
  final void Function(double pan, double tilt, String label) onMove;
  final VoidCallback onSnapshot;

  const _FullscreenLivePage({
    required this.api,
    required this.onMove,
    required this.onSnapshot,
  });

  @override
  Widget build(BuildContext context) {
    Offset? start;
    bool moved = false;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onPanStart: (d) {
                start = d.localPosition;
                moved = false;
              },
              onPanUpdate: (d) {
                if (start == null || moved) return;
                final delta = d.localPosition - start!;
                if (delta.distance < 36) return;
                moved = true;
                if (delta.dx.abs() > delta.dy.abs()) {
                  onMove(delta.dx > 0 ? 0.75 : -0.75, 0, delta.dx > 0 ? 'Direita' : 'Esquerda');
                } else {
                  onMove(0, delta.dy < 0 ? 0.75 : -0.75, delta.dy < 0 ? 'Subindo' : 'Descendo');
                }
              },
              child: InteractiveViewer(
                minScale: 1.0,
                maxScale: 4.0,
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: MjpegViewer(
                      streamUrl: api.liveMjpegUrl,
                      snapshotUrl: api.liveSnapshotUrl,
                      isDemoMode: api.isDemoMode,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 12,
              left: 12,
              child: IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            Positioned(
              bottom: 18,
              right: 18,
              child: FloatingActionButton.extended(
                backgroundColor: AppTheme.cyan,
                foregroundColor: Colors.black,
                onPressed: onSnapshot,
                icon: const Icon(Icons.camera_alt_rounded),
                label: const Text('Foto', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DockButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool filled;
  final bool active;
  final bool busy;
  final VoidCallback onTap;

  const _DockButton({
    required this.icon,
    required this.label,
    required this.color,
    this.filled = false,
    this.active = false,
    this.busy = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = filled
        ? color
        : active
            ? color.withValues(alpha: 0.22)
            : AppTheme.cardSurface(context);
    final fg = filled
        ? const Color(0xFF04101B)
        : active
            ? color
            : AppTheme.primaryText(context);

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: filled || active ? color : Colors.white.withValues(alpha: 0.08),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                )
              else
                Icon(icon, size: 22, color: filled ? fg : color),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HudPill extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String label;

  const _HudPill({required this.color, required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withValues(alpha: 0.65)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.4),
          ),
        ],
      ),
    );
  }
}

class _PtzHoldBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final VoidCallback onHoldStart;
  final VoidCallback onHoldEnd;

  const _PtzHoldBtn({
    required this.icon,
    required this.onTap,
    required this.onHoldStart,
    required this.onHoldEnd,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onLongPressStart: (_) => onHoldStart(),
      onLongPressEnd: (_) => onHoldEnd(),
      child: Material(
        color: AppTheme.cardSurface(context),
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Padding(
            padding: const EdgeInsets.all(11),
            child: Icon(icon, size: 32, color: AppTheme.primaryText(context)),
          ),
        ),
      ),
    );
  }
}

class _ShareTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _ShareTile({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 26),
            const SizedBox(height: 6),
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ],
        ),
      ),
    );
  }
}
