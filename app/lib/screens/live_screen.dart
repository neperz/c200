import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/hub_api.dart';
import '../theme/app_theme.dart';
import '../widgets/mjpeg_viewer.dart';

class LiveScreen extends StatefulWidget {
  final HubApi api;
  final VoidCallback onOpenSettings;

  const LiveScreen({
    super.key,
    required this.api,
    required this.onOpenSettings,
  });

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  bool _shutterFlash = false;
  bool _busySnapshot = false;
  Offset _demoPanTilt = Offset.zero;
  String? _ptzFeedback;

  Future<void> _move(double pan, double tilt, String label) async {
    HapticFeedback.lightImpact();
    setState(() {
      _ptzFeedback = label;
      _demoPanTilt = Offset(
        (_demoPanTilt.dx + pan * 0.4).clamp(-1.0, 1.0),
        (_demoPanTilt.dy + tilt * 0.4).clamp(-1.0, 1.0),
      );
    });
    try {
      await widget.api.movePtz(pan, tilt, durationMs: 420);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PTZ: $e')));
      }
    }
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (mounted && _ptzFeedback == label) {
        setState(() => _ptzFeedback = null);
      }
    });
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Home: $e')));
      }
    }
    Future<void>.delayed(const Duration(seconds: 1), () {
      if (mounted) setState(() => _ptzFeedback = null);
    });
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
          content: Text(item != null ? '📸 Instantâneo salvo na Linha do Tempo!' : 'Falha ao capturar.'),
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

  Future<void> _openQuickShareSheet({String? itemId, String? mediaUrl}) async {
    final cam = widget.api.status.cameraName;
    final now = TimeOfDay.now().format(context);
    final defaultMsg = '📸 Registro ao vivo da câmera $cam às $now.';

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
                'Compartilhar Instantâneo',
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
                            subject: '[$cam] Instantâneo $now',
                            message: defaultMsg,
                            itemId: itemId,
                            attachLiveSnapshot: itemId == null,
                          );
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('✉️ E-mail pronto/enviado!')),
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
                      label: 'Mais...',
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
        title: const Text('Salvar Posição Atual'),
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('⭐ Posição "$name" salva!')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.api.status;
    final isDemo = widget.api.isDemoMode;
    final usedMb = (status.totalBytes / (1024 * 1024)).toStringAsFixed(0);
    final maxGb = (status.maxBytes / (1024 * 1024 * 1024)).clamp(1, 999).toStringAsFixed(0);

    return RefreshIndicator(
      color: AppTheme.cyan,
      onRefresh: widget.api.refreshAll,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          // Header banner if in demo mode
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
                  const Expanded(
                    child: Text(
                      'Modo Demo ativo. Conecte ao Hub local para ver a Tapo C200 ao vivo.',
                      style: TextStyle(fontSize: 12.5, color: AppTheme.textPrimary),
                    ),
                  ),
                  TextButton(
                    onPressed: widget.onOpenSettings,
                    child: const Text('Configurar', style: TextStyle(color: AppTheme.amber)),
                  ),
                ],
              ),
            ),

          // Live Video Cinema Frame
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MjpegViewer(
                    streamUrl: widget.api.liveMjpegUrl,
                    snapshotUrl: widget.api.liveSnapshotUrl,
                    isDemoMode: isDemo,
                    demoPanTilt: _demoPanTilt,
                  ),
                  // Shutter flash overlay
                  IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _shutterFlash ? 0.85 : 0.0,
                      duration: const Duration(milliseconds: 160),
                      child: Container(color: Colors.white),
                    ),
                  ),
                  // Top HUD overlays
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 12,
                    child: Row(
                      children: [
                        _HudPill(
                          color: isDemo ? AppTheme.violet : AppTheme.coral,
                          icon: Icons.fiber_manual_record_rounded,
                          label: isDemo ? 'DEMO' : 'AO VIVO',
                        ),
                        const SizedBox(width: 8),
                        if (status.recording)
                          const _HudPill(
                            color: AppTheme.mint,
                            icon: Icons.sd_storage_rounded,
                            label: 'REC',
                          ),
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
                  // Bottom camera label
                  Positioned(
                    bottom: 10,
                    left: 12,
                    right: 12,
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${status.cameraName} • ${status.cameraIp}',
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 14),

          // Quick Actions Bar (Snapshot, Rec, WhatsApp, Share)
          Row(
            children: [
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: _busySnapshot ? null : _takeSnapshot,
                  icon: _busySnapshot
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                        )
                      : const Icon(Icons.camera_alt_rounded),
                  label: const Text('Instantâneo'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _QuickActionChip(
                  icon: status.recording ? Icons.stop_circle_rounded : Icons.fiber_manual_record_rounded,
                  label: status.recording ? 'Gravando' : 'Gravar',
                  active: status.recording,
                  activeColor: AppTheme.coral,
                  onTap: () => widget.api.toggleRecording(!status.recording),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _QuickActionChip(
                  icon: Icons.send_rounded,
                  label: 'Enviar',
                  active: false,
                  activeColor: AppTheme.mint,
                  onTap: () => _openQuickShareSheet(),
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),

          // PTZ Control Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.control_camera_rounded, color: AppTheme.cyan),
                      const SizedBox(width: 8),
                      const Text(
                        'Controle da Câmera (PTZ)',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _home,
                        icon: const Icon(Icons.home_rounded, size: 18),
                        label: const Text('Centro'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: SizedBox(
                      width: 210,
                      height: 210,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            width: 196,
                            height: 196,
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
                            top: 12,
                            child: _PtzBtn(
                              icon: Icons.keyboard_arrow_up_rounded,
                              onTap: () => _move(0, 0.7, 'Subindo ↑'),
                            ),
                          ),
                          Positioned(
                            bottom: 12,
                            child: _PtzBtn(
                              icon: Icons.keyboard_arrow_down_rounded,
                              onTap: () => _move(0, -0.7, 'Descendo ↓'),
                            ),
                          ),
                          Positioned(
                            left: 12,
                            child: _PtzBtn(
                              icon: Icons.keyboard_arrow_left_rounded,
                              onTap: () => _move(-0.7, 0, 'Esquerda ←'),
                            ),
                          ),
                          Positioned(
                            right: 12,
                            child: _PtzBtn(
                              icon: Icons.keyboard_arrow_right_rounded,
                              onTap: () => _move(0.7, 0, 'Direita →'),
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
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      const Text(
                        'Posições Favoritas',
                        style: TextStyle(fontSize: 13, color: AppTheme.textMuted, fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      InkWell(
                        onTap: _addPresetDialog,
                        borderRadius: BorderRadius.circular(10),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          child: Row(
                            children: [
                              Icon(Icons.add_rounded, size: 16, color: AppTheme.cyan),
                              SizedBox(width: 4),
                              Text('Salvar atual', style: TextStyle(fontSize: 12.5, color: AppTheme.cyan)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: widget.api.presets.isEmpty
                        ? [
                            const Text(
                              'Nenhum ponto salvo ainda. Mova a câmera e toque em "Salvar atual".',
                              style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                            )
                          ]
                        : widget.api.presets
                            .map(
                              (p) => ActionChip(
                                avatar: const Icon(Icons.place_rounded, size: 16, color: AppTheme.violet),
                                label: Text(p.name),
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

          const SizedBox(height: 14),

          // Compact Storage + AI Status Row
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
                            Icon(Icons.cloud_done_rounded, size: 18, color: AppTheme.mint),
                            SizedBox(width: 6),
                            Text('Armazenamento', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '$usedMb MB / $maxGb GB',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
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
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.auto_awesome_rounded, size: 18, color: AppTheme.violet),
                            SizedBox(width: 6),
                            Text('IA Gemini', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          status.aiProvider == 'gemini' ? 'Ativo ✨' : 'Modo Demo',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          status.aiModel,
                          style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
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

class _PtzBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _PtzBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surface,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, size: 30, color: AppTheme.textPrimary),
        ),
      ),
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback onTap;

  const _QuickActionChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.activeColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: active ? activeColor.withValues(alpha: 0.18) : AppTheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: active ? activeColor : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: active ? activeColor : AppTheme.textPrimary),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: active ? activeColor : AppTheme.textPrimary,
                ),
              ),
            ),
          ],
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
