import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_i18n.dart';
import '../models/hub_models.dart';
import '../services/hub_api.dart';
import '../theme/app_theme.dart';
import '../widgets/mjpeg_viewer.dart';

class MosaicScreen extends StatefulWidget {
  final HubApi api;
  final AppPrefs prefs;
  final void Function(String cameraId) onEnterCamera;

  const MosaicScreen({
    super.key,
    required this.api,
    required this.prefs,
    required this.onEnterCamera,
  });

  @override
  State<MosaicScreen> createState() => _MosaicScreenState();
}

class _MosaicScreenState extends State<MosaicScreen> {
  int _columns = 2; // 1, 2, or 3

  Future<void> _openAddCameraDialog() async {
    final nameCtrl = TextEditingController();
    final ipCtrl = TextEditingController(text: '192.168.15.');
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    String streamPath = 'stream2';

    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: SingleChildScrollView(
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
                Text(
                  widget.prefs.t('add_camera_title'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.prefs.t('add_camera_sub'),
                  style: TextStyle(fontSize: 12.5, color: AppTheme.mutedText(context)),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Nome da câmera',
                    hintText: 'Ex: Garagem, Varanda, Entrada...',
                    prefixIcon: Icon(Icons.videocam_rounded),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ipCtrl,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'IP na rede local',
                    hintText: '192.168.15.114',
                    prefixIcon: Icon(Icons.router_rounded),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: streamPath,
                  decoration: const InputDecoration(labelText: 'Qualidade do vídeo'),
                  items: const [
                    DropdownMenuItem(value: 'stream2', child: Text('HD Leve (ideal para Mosaico)')),
                    DropdownMenuItem(value: 'stream1', child: Text('Full HD (1080p)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setModalState(() => streamPath = v);
                  },
                ),
                const SizedBox(height: 10),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text(
                    'Usuário e senha próprios (opcional)',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Se deixar em branco, usa as credenciais padrão do c200.key.',
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                  ),
                  children: [
                    const SizedBox(height: 6),
                    TextField(
                      controller: userCtrl,
                      decoration: const InputDecoration(labelText: 'Usuário da câmera'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: passCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Senha da câmera'),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () async {
                      final name = nameCtrl.text.trim();
                      final ip = ipCtrl.text.trim();
                      if (name.isEmpty || ip.isEmpty) return;
                      final ok = await widget.api.addCamera(
                        name: name,
                        ip: ip,
                        streamPath: streamPath,
                        user: userCtrl.text.trim(),
                        pass: passCtrl.text.trim(),
                      );
                      if (ctx.mounted) Navigator.pop(ctx, ok);
                    },
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Adicionar ao Mosaico'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (added == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('📹 Nova câmera adicionada ao Mosaico!')),
      );
    }
  }

  void _openMonitorWallFullscreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullscreenMonitorWall(
          api: widget.api,
          initialColumns: _columns,
          onSelectCamera: (id) {
            Navigator.pop(context);
            widget.onEnterCamera(id);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cameras = widget.api.cameras;
    final isWide = MediaQuery.of(context).size.width >= 820;
    final effectiveCols = _columns == 1 ? 1 : (isWide ? _columns : (_columns > 2 ? 2 : _columns));

    return Column(
      children: [
        // Top control bar: layout selector + Monitor Fullscreen + Add Camera
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
          child: Row(
            children: [
              SegmentedButton<int>(
                showSelectedIcon: false,
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: WidgetStateProperty.resolveWith((s) =>
                      s.contains(WidgetState.selected)
                          ? AppTheme.cyan.withValues(alpha: 0.22)
                          : AppTheme.cardSurface(context)),
                ),
                segments: const [
                  ButtonSegment(value: 1, label: Text('1×1')),
                  ButtonSegment(value: 2, label: Text('2×2')),
                  ButtonSegment(value: 3, label: Text('3×3')),
                ],
                selected: {_columns},
                onSelectionChanged: (set) => setState(() => _columns = set.first),
              ),
              const Spacer(),
              IconButton.filledTonal(
                tooltip: widget.prefs.t('monitor_tv'),
                onPressed: _openMonitorWallFullscreen,
                icon: const Icon(Icons.tv_rounded, color: AppTheme.cyan),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _openAddCameraDialog,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(widget.prefs.t('add_camera')),
              ),
            ],
          ),
        ),

        // Multi-camera Mosaic Grid
        Expanded(
          child: RefreshIndicator(
            color: AppTheme.cyan,
            onRefresh: widget.api.fetchCameras,
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 28),
              physics: const AlwaysScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: effectiveCols,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: effectiveCols == 1 ? 16 / 10 : 16 / 11,
              ),
              itemCount: cameras.length + 1,
              itemBuilder: (ctx, index) {
                if (index == cameras.length) {
                  return _AddCameraTile(
                    label: widget.prefs.t('add_camera_title'),
                    onTap: _openAddCameraDialog,
                  );
                }
                final cam = cameras[index];
                final isActive = cam.id == widget.api.activeCameraId;
                return _CameraMosaicTile(
                  cam: cam,
                  api: widget.api,
                  isActive: isActive,
                  canDelete: cameras.length > 1,
                  onEnter: () {
                    HapticFeedback.selectionClick();
                    widget.onEnterCamera(cam.id);
                  },
                  onSnapshot: () async {
                    HapticFeedback.mediumImpact();
                    final messenger = ScaffoldMessenger.of(context);
                    await widget.api.captureSnapshot(cameraId: cam.id);
                    if (mounted) {
                      messenger.showSnackBar(
                        SnackBar(content: Text('📸 Foto salva de "${cam.name}"!')),
                      );
                    }
                  },
                  onDelete: () async {
                    await widget.api.deleteCamera(cam.id);
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _CameraMosaicTile extends StatelessWidget {
  final CameraInfo cam;
  final HubApi api;
  final bool isActive;
  final bool canDelete;
  final VoidCallback onEnter;
  final VoidCallback onSnapshot;
  final VoidCallback onDelete;

  const _CameraMosaicTile({
    required this.cam,
    required this.api,
    required this.isActive,
    required this.canDelete,
    required this.onEnter,
    required this.onSnapshot,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onEnter,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isActive ? AppTheme.cyan : Colors.white.withValues(alpha: 0.1),
            width: isActive ? 2 : 1,
          ),
          color: AppTheme.surface,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            MjpegViewer(
              streamUrl: api.mjpegUrlFor(cam, mosaic: true),
              snapshotUrl: api.snapshotUrlFor(cam),
              isDemoMode: api.isDemoMode,
            ),
            // Top bar: Live badge + delete menu
            Positioned(
              top: 8,
              left: 8,
              right: 8,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.circle,
                          size: 7,
                          color: api.isDemoMode ? AppTheme.violet : AppTheme.coral,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          api.isDemoMode ? 'DEMO' : 'AO VIVO',
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  if (canDelete)
                    Material(
                      color: Colors.black54,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: onDelete,
                        child: const Padding(
                          padding: EdgeInsets.all(5),
                          child: Icon(Icons.close_rounded, size: 14, color: Colors.white70),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Bottom gradient with camera name + quick snapshot + enter arrow
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 18, 8, 8),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            cam.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                          Text(
                            cam.ip,
                            style: const TextStyle(fontSize: 10.5, color: Colors.white70),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Foto rápida',
                      onPressed: onSnapshot,
                      icon: const Icon(Icons.camera_alt_rounded, size: 18, color: AppTheme.cyan),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddCameraTile extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _AddCameraTile({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark(context);
    final accent = isDark ? AppTheme.cyan : AppTheme.lightCyan;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: AppTheme.cardSurface(context).withValues(alpha: 0.8),
          border: Border.all(
            color: accent.withValues(alpha: 0.35),
            width: 1.5,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_circle_outline_rounded, size: 34, color: accent),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: accent),
            ),
            const SizedBox(height: 2),
            Text(
              'Tapo / ONVIF / RTSP',
              style: TextStyle(fontSize: 11, color: AppTheme.mutedText(context)),
            ),
          ],
        ),
      ),
    );
  }
}

class _FullscreenMonitorWall extends StatelessWidget {
  final HubApi api;
  final int initialColumns;
  final void Function(String cameraId) onSelectCamera;

  const _FullscreenMonitorWall({
    required this.api,
    required this.initialColumns,
    required this.onSelectCamera,
  });

  @override
  Widget build(BuildContext context) {
    final cams = api.cameras;
    final cols = cams.length <= 1 ? 1 : (cams.length <= 4 ? 2 : 3);

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            GridView.builder(
              padding: const EdgeInsets.all(6),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 6,
                mainAxisSpacing: 6,
                childAspectRatio: 16 / 9,
              ),
              itemCount: cams.length,
              itemBuilder: (_, i) {
                final cam = cams[i];
                return GestureDetector(
                  onTap: () => onSelectCamera(cam.id),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        MjpegViewer(
                          streamUrl: api.mjpegUrlFor(cam, mosaic: true),
                          snapshotUrl: api.snapshotUrlFor(cam),
                          isDemoMode: api.isDemoMode,
                        ),
                        Positioned(
                          left: 8,
                          bottom: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              cam.name,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            Positioned(
              top: 10,
              right: 10,
              child: IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
