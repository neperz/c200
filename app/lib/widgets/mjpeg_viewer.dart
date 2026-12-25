import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../theme/app_theme.dart';

class MjpegViewer extends StatefulWidget {
  final String streamUrl;
  final String snapshotUrl;
  final bool isDemoMode;
  final Offset demoPanTilt;

  const MjpegViewer({
    super.key,
    required this.streamUrl,
    required this.snapshotUrl,
    required this.isDemoMode,
    this.demoPanTilt = Offset.zero,
  });

  @override
  State<MjpegViewer> createState() => _MjpegViewerState();
}

class _MjpegViewerState extends State<MjpegViewer> with SingleTickerProviderStateMixin {
  Uint8List? _frame;
  http.Client? _client;
  StreamSubscription<List<int>>? _sub;
  Timer? _pollTimer;
  String? _error;
  late final AnimationController _radarCtrl;

  @override
  void initState() {
    super.initState();
    _radarCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 4))..repeat();
    if (!widget.isDemoMode) {
      _startStream();
    }
  }

  @override
  void didUpdateWidget(covariant MjpegViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isDemoMode != widget.isDemoMode || oldWidget.streamUrl != widget.streamUrl) {
      _stopStream();
      if (!widget.isDemoMode) {
        _startStream();
      }
    }
  }

  void _stopStream() {
    _sub?.cancel();
    _sub = null;
    _client?.close();
    _client = null;
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> _startStream() async {
    _stopStream();
    setState(() => _error = null);
    final client = http.Client();
    _client = client;

    try {
      final req = http.Request('GET', Uri.parse(widget.streamUrl));
      final resp = await client.send(req).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) {
        throw Exception('HTTP ${resp.statusCode}');
      }

      final buffer = <int>[];
      _sub = resp.stream.listen(
        (chunk) {
          buffer.addAll(chunk);
          if (buffer.length > 1024 * 1024) {
            buffer.removeRange(0, buffer.length - 256 * 1024);
          }

          while (true) {
            int start = -1;
            for (int i = 0; i < buffer.length - 1; i++) {
              if (buffer[i] == 0xFF && buffer[i + 1] == 0xD8) {
                start = i;
                break;
              }
            }
            if (start == -1) break;

            int end = -1;
            for (int i = start + 2; i < buffer.length - 1; i++) {
              if (buffer[i] == 0xFF && buffer[i + 1] == 0xD9) {
                end = i + 2;
                break;
              }
            }
            if (end == -1) break;

            final frame = Uint8List.fromList(buffer.sublist(start, end));
            buffer.removeRange(0, end);
            if (mounted) {
              setState(() {
                _frame = frame;
                _error = null;
              });
            }
          }
        },
        onError: (_) => _startSnapshotFallback(),
        onDone: () {
          if (mounted && !widget.isDemoMode) {
            _startSnapshotFallback();
          }
        },
        cancelOnError: true,
      );
    } catch (_) {
      _startSnapshotFallback();
    }
  }

  void _startSnapshotFallback() {
    _sub?.cancel();
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 350), (_) async {
      if (!mounted || widget.isDemoMode) return;
      try {
        final resp = await http
            .get(Uri.parse('${widget.snapshotUrl}?t=${DateTime.now().millisecondsSinceEpoch}'))
            .timeout(const Duration(seconds: 4));
        if (resp.statusCode == 200 && resp.bodyBytes.length > 100 && mounted) {
          setState(() {
            _frame = resp.bodyBytes;
            _error = null;
          });
        }
      } catch (e) {
        if (mounted && _frame == null) {
          setState(() => _error = 'Reconectando stream...');
        }
      }
    });
  }

  @override
  void dispose() {
    _stopStream();
    _radarCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isDemoMode) {
      return _buildDemoPreview();
    }

    if (_frame != null) {
      return Image.memory(
        _frame!,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        width: double.infinity,
        height: double.infinity,
      );
    }

    return Container(
      color: const Color(0xFF060A14),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 34,
            height: 34,
            child: CircularProgressIndicator(strokeWidth: 3, color: AppTheme.cyan),
          ),
          const SizedBox(height: 12),
          Text(
            _error ?? 'Conectando à Tapo C200...',
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _buildDemoPreview() {
    return AnimatedBuilder(
      animation: _radarCtrl,
      builder: (context, _) {
        final now = DateTime.now();
        final clock =
            '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
        return Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0E1B36), Color(0xFF1A103D), Color(0xFF0B253A)],
            ),
          ),
          child: Stack(
            children: [
              // Animated grid + pan/tilt reticle
              Positioned.fill(
                child: CustomPaint(
                  painter: _DemoHudPainter(
                    progress: _radarCtrl.value,
                    panTilt: widget.demoPanTilt,
                  ),
                ),
              ),
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.cyan.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                        border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.5)),
                      ),
                      child: const Icon(Icons.videocam_rounded, color: AppTheme.cyan, size: 32),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Modo Demonstração Interativo',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Teste o controle PTZ, Instantâneo e IA • $clock',
                      style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DemoHudPainter extends CustomPainter {
  final double progress;
  final Offset panTilt;

  _DemoHudPainter({required this.progress, required this.panTilt});

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.05)
      ..strokeWidth = 1;
    const step = 36.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final cx = size.width / 2 + panTilt.dx * 48;
    final cy = size.height / 2 - panTilt.dy * 32;
    final ringPaint = Paint()
      ..color = AppTheme.cyan.withValues(alpha: 0.22 * (1 - progress))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawCircle(Offset(cx, cy), 24 + progress * 90, ringPaint);
  }

  @override
  bool shouldRepaint(covariant _DemoHudPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.panTilt != panTilt;
}
