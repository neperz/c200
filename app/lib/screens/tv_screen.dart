import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_i18n.dart';
import '../services/hub_api.dart';
import '../theme/app_theme.dart';

class TvScreen extends StatefulWidget {
  final HubApi api;
  final AppPrefs prefs;

  const TvScreen({super.key, required this.api, required this.prefs});

  @override
  State<TvScreen> createState() => _TvScreenState();
}

class _TvScreenState extends State<TvScreen> {
  Map<String, dynamic> _tv = {
    'online': false,
    'powerState': 'standby',
    'name': 'tv julu',
    'model': 'UN58U8000HGXZD',
    'ip': '192.168.0.4',
    'paired': false,
  };
  bool _busy = false;

  static const _apps = [
    ('YouTube', '111299001912', Icons.play_circle_filled_rounded, Color(0xFFFF0033)),
    ('Netflix', '3201907018807', Icons.movie_rounded, Color(0xFFE50914)),
    ('Prime Video', '3201910019365', Icons.live_tv_rounded, Color(0xFF00A8E1)),
    ('Disney+', '3201901017640', Icons.auto_awesome_rounded, Color(0xFF113CCF)),
    ('Globoplay', '3201708014618', Icons.tv_rounded, Color(0xFFFF4D00)),
    ('Spotify', '3201606009684', Icons.music_note_rounded, Color(0xFF1DB954)),
  ];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final status = await widget.api.fetchTvStatus();
      if (mounted && status.isNotEmpty) {
        setState(() => _tv = status);
      }
    } catch (_) {}
  }

  Future<void> _run(Future<void> Function() action, String okMsg) async {
    HapticFeedback.lightImpact();
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(okMsg)));
      }
      await _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.prefs.t;
    final online = _tv['online'] == true;
    final paired = _tv['paired'] == true;
    final isDark = AppTheme.isDark(context);

    return Scaffold(
      appBar: AppBar(
        title: Text('${t('tv_title')} • ${_tv['name'] ?? 'tv julu'}'),
        actions: [
          IconButton(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: AppTheme.cyan,
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            // TV Status + Power + Pair Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: (online ? AppTheme.mint : AppTheme.amber).withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(
                            Icons.tv_rounded,
                            color: online ? AppTheme.mint : AppTheme.amber,
                            size: 26,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_tv['name'] ?? 'tv julu'}',
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                              ),
                              Text(
                                '${_tv['model'] ?? 'UN58U8000HGXZD'} • ${_tv['ip'] ?? '192.168.0.4'}',
                                style: TextStyle(fontSize: 12, color: AppTheme.mutedText(context)),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: (online ? AppTheme.mint : AppTheme.amber).withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            online ? t('tv_on') : t('tv_standby'),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: online
                                  ? (isDark ? AppTheme.mint : const Color(0xFF047857))
                                  : (isDark ? AppTheme.amber : const Color(0xFFB45309)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.mint,
                              foregroundColor: const Color(0xFF04101B),
                            ),
                            onPressed: _busy ? null : () => _run(widget.api.wakeTv, '📺 Sinal Wake-on-LAN enviado!'),
                            icon: const Icon(Icons.power_settings_new_rounded, size: 18),
                            label: Text(t('tv_wake')),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.coral,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: _busy
                                ? null
                                : () => _run(() => widget.api.sendTvKey('KEY_POWER'), '📺 Comando Power enviado!'),
                            icon: const Icon(Icons.power_off_rounded, size: 18),
                            label: Text(t('tv_power')),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _run(
                                  widget.api.pairTv,
                                  '✅ TV pareada com sucesso! Token salvo no Hub.',
                                ),
                        style: OutlinedButton.styleFrom(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                        icon: Icon(
                          paired ? Icons.verified_rounded : Icons.link_rounded,
                          color: paired ? AppTheme.mint : AppTheme.cyan,
                          size: 18,
                        ),
                        label: Text(paired ? t('tv_paired') : t('tv_pair')),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Hero: Open C200 Camera directly on 58" TV!
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.violet,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                ),
                onPressed: _busy
                    ? null
                    : () => _run(
                          widget.api.openCameraOnTv,
                          '📹 Abrindo C200 Vision no navegador da tv julu!',
                        ),
                icon: const Icon(Icons.cast_connected_rounded),
                label: Text(t('tv_open_cam')),
              ),
            ),

            const SizedBox(height: 14),

            // Remote Control Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.settings_remote_rounded, color: AppTheme.cyan, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          t('tv_remote'),
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    // Volume + Mute + Channel row
                    Row(
                      children: [
                        Expanded(
                          child: _RemoteKeyBtn(
                            icon: Icons.volume_down_rounded,
                            label: 'Vol -',
                            onTap: () => _run(() => widget.api.sendTvKey('KEY_VOLDOWN'), '🔉 Volume -'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _RemoteKeyBtn(
                            icon: Icons.volume_off_rounded,
                            label: 'Mudo',
                            onTap: () => _run(() => widget.api.sendTvKey('KEY_MUTE'), '🔇 Mudo'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _RemoteKeyBtn(
                            icon: Icons.volume_up_rounded,
                            label: 'Vol +',
                            onTap: () => _run(() => widget.api.sendTvKey('KEY_VOLUP'), '🔊 Volume +'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    // D-Pad
                    SizedBox(
                      width: 204,
                      height: 204,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            width: 192,
                            height: 192,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppTheme.highSurface(context),
                              border: Border.all(color: AppTheme.borderSubtle(context)),
                            ),
                          ),
                          Positioned(
                            top: 8,
                            child: IconButton(
                              iconSize: 32,
                              onPressed: () => _run(() => widget.api.sendTvKey('KEY_UP'), '↑'),
                              icon: const Icon(Icons.keyboard_arrow_up_rounded),
                            ),
                          ),
                          Positioned(
                            bottom: 8,
                            child: IconButton(
                              iconSize: 32,
                              onPressed: () => _run(() => widget.api.sendTvKey('KEY_DOWN'), '↓'),
                              icon: const Icon(Icons.keyboard_arrow_down_rounded),
                            ),
                          ),
                          Positioned(
                            left: 8,
                            child: IconButton(
                              iconSize: 32,
                              onPressed: () => _run(() => widget.api.sendTvKey('KEY_LEFT'), '←'),
                              icon: const Icon(Icons.keyboard_arrow_left_rounded),
                            ),
                          ),
                          Positioned(
                            right: 8,
                            child: IconButton(
                              iconSize: 32,
                              onPressed: () => _run(() => widget.api.sendTvKey('KEY_RIGHT'), '→'),
                              icon: const Icon(Icons.keyboard_arrow_right_rounded),
                            ),
                          ),
                          InkWell(
                            onTap: () => _run(() => widget.api.sendTvKey('KEY_ENTER'), 'OK'),
                            borderRadius: BorderRadius.circular(99),
                            child: Container(
                              width: 64,
                              height: 64,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppTheme.cyan.withValues(alpha: 0.22),
                                border: Border.all(color: AppTheme.cyan, width: 1.5),
                              ),
                              child: const Text('OK', style: TextStyle(fontWeight: FontWeight.w800)),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    // Nav keys: Back, Home, Source, Play/Pause
                    Row(
                      children: [
                        Expanded(
                          child: _RemoteKeyBtn(
                            icon: Icons.arrow_back_rounded,
                            label: 'Voltar',
                            onTap: () => _run(() => widget.api.sendTvKey('KEY_RETURN'), '↩️ Voltar'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _RemoteKeyBtn(
                            icon: Icons.home_rounded,
                            label: 'Home',
                            onTap: () => _run(() => widget.api.sendTvKey('KEY_HOME'), '🏠 Home'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _RemoteKeyBtn(
                            icon: Icons.input_rounded,
                            label: 'HDMI',
                            onTap: () => _run(() => widget.api.sendTvKey('KEY_SOURCE'), '🔌 Source'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _RemoteKeyBtn(
                            icon: Icons.play_arrow_rounded,
                            label: 'Play',
                            onTap: () => _run(() => widget.api.sendTvKey('KEY_PLAY'), '⏯️ Play'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 14),

            // Quick Apps Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.apps_rounded, color: AppTheme.violet, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          t('tv_apps'),
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _apps
                          .map(
                            (app) => ActionChip(
                              avatar: Icon(app.$3, size: 18, color: app.$4),
                              label: Text(app.$1, style: const TextStyle(fontWeight: FontWeight.w700)),
                              backgroundColor: AppTheme.highSurface(context),
                              side: BorderSide(color: AppTheme.borderSubtle(context)),
                              onPressed: _busy
                                  ? null
                                  : () => _run(
                                        () => widget.api.launchTvApp(app.$2),
                                        '📺 Abrindo ${app.$1} na tv julu!',
                                      ),
                            ),
                          )
                          .toList(),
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

class _RemoteKeyBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _RemoteKeyBtn({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.highSurface(context),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20),
              const SizedBox(height: 2),
              Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}
