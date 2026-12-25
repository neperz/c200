import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'l10n/app_i18n.dart';
import 'screens/ai_screen.dart';
import 'screens/live_screen.dart';
import 'screens/mosaic_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/timeline_screen.dart';
import 'screens/tv_screen.dart';
import 'services/hub_api.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Future.wait([
    initializeDateFormatting('pt_BR'),
    initializeDateFormatting('en_US'),
    initializeDateFormatting('es_ES'),
  ]);
  runApp(const C200VisionApp());
}

class C200VisionApp extends StatefulWidget {
  const C200VisionApp({super.key});

  @override
  State<C200VisionApp> createState() => _C200VisionAppState();
}

class _C200VisionAppState extends State<C200VisionApp> {
  final HubApi _api = HubApi();
  final AppPrefs _prefs = AppPrefs();
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _prefs.init();
    _api.init();
  }

  @override
  void dispose() {
    _api.dispose();
    _prefs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_api, _prefs]),
      builder: (context, _) {
        return MaterialApp(
          title: 'C200 Vision',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: _prefs.themeMode,
          home: Builder(
            builder: (ctx) {
              final isWide = MediaQuery.of(ctx).size.width >= 900;
              final isDark = Theme.of(ctx).brightness == Brightness.dark;
              final t = _prefs.t;
              final titles = [
                t('title_mosaic'),
                _api.activeCamera.name,
                t('title_timeline'),
                t('title_ai'),
                t('title_settings'),
              ];

              void selectTab(int index) {
                setState(() => _tab = index);
                if (index == 0) _api.fetchCameras();
                if (index == 2) _api.fetchTimeline();
              }

              final pages = [
                MosaicScreen(
                  api: _api,
                  prefs: _prefs,
                  onEnterCamera: (camId) async {
                    await _api.selectCamera(camId);
                    setState(() => _tab = 1);
                  },
                ),
                LiveScreen(
                  api: _api,
                  prefs: _prefs,
                  onOpenSettings: () => setState(() => _tab = 4),
                  onOpenAi: () => setState(() => _tab = 3),
                ),
                TimelineScreen(api: _api, prefs: _prefs),
                AiScreen(
                  api: _api,
                  prefs: _prefs,
                  onOpenSettings: () => setState(() => _tab = 4),
                ),
                SettingsScreen(api: _api, prefs: _prefs),
              ];

              return Scaffold(
                appBar: AppBar(
                  title: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          gradient: const LinearGradient(
                            colors: [AppTheme.cyan, AppTheme.violet],
                          ),
                        ),
                        child: const Icon(Icons.visibility_rounded, size: 18, color: Colors.black),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          titles[_tab],
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    IconButton(
                      tooltip: t('tv_title'),
                      onPressed: () {
                        Navigator.of(ctx).push(
                          MaterialPageRoute<void>(
                            builder: (_) => TvScreen(api: _api, prefs: _prefs),
                          ),
                        );
                      },
                      icon: const Icon(Icons.tv_rounded, size: 20),
                    ),
                    IconButton(
                      tooltip: isDark ? t('theme_light') : t('theme_dark'),
                      onPressed: () => _prefs.toggleThemeQuick(Theme.of(ctx).brightness),
                      icon: Icon(
                        isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                        size: 20,
                      ),
                    ),
                    GestureDetector(
                      onTap: _api.refreshAll,
                      child: Container(
                        margin: const EdgeInsets.only(right: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: (_api.status.online ? AppTheme.mint : AppTheme.amber)
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: (_api.status.online ? AppTheme.mint : AppTheme.amber)
                                .withValues(alpha: 0.55),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.circle,
                              size: 8,
                              color: _api.status.online ? AppTheme.mint : AppTheme.amber,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _api.status.online ? t('status_connected') : t('status_demo'),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: _api.status.online
                                    ? (isDark ? AppTheme.mint : const Color(0xFF047857))
                                    : (isDark ? AppTheme.amber : const Color(0xFFB45309)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                body: isWide
                    ? Row(
                        children: [
                          NavigationRail(
                            selectedIndex: _tab,
                            onDestinationSelected: selectTab,
                            backgroundColor: isDark ? const Color(0xFF0E1529) : AppTheme.lightSurface,
                            indicatorColor:
                                (isDark ? AppTheme.cyan : AppTheme.lightCyan).withValues(alpha: 0.18),
                            labelType: NavigationRailLabelType.all,
                            destinations: [
                              NavigationRailDestination(
                                icon: const Icon(Icons.grid_view_outlined),
                                selectedIcon: const Icon(Icons.grid_view_rounded),
                                label: Text(t('tab_mosaic')),
                              ),
                              NavigationRailDestination(
                                icon: const Icon(Icons.videocam_outlined),
                                selectedIcon: const Icon(Icons.videocam_rounded),
                                label: Text(t('tab_live')),
                              ),
                              NavigationRailDestination(
                                icon: const Icon(Icons.photo_library_outlined),
                                selectedIcon: const Icon(Icons.photo_library_rounded),
                                label: Text(t('tab_timeline')),
                              ),
                              NavigationRailDestination(
                                icon: const Icon(Icons.auto_awesome_outlined),
                                selectedIcon: const Icon(Icons.auto_awesome_rounded),
                                label: Text(t('tab_ai')),
                              ),
                              NavigationRailDestination(
                                icon: const Icon(Icons.tune_rounded),
                                selectedIcon: const Icon(Icons.tune_rounded),
                                label: Text(t('tab_settings')),
                              ),
                            ],
                          ),
                          Expanded(
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 1100),
                                child: pages[_tab],
                              ),
                            ),
                          ),
                        ],
                      )
                    : pages[_tab],
                bottomNavigationBar: isWide
                    ? null
                    : NavigationBar(
                        selectedIndex: _tab,
                        onDestinationSelected: selectTab,
                        destinations: [
                          NavigationDestination(
                            icon: const Icon(Icons.grid_view_outlined),
                            selectedIcon: const Icon(Icons.grid_view_rounded),
                            label: t('tab_mosaic'),
                          ),
                          NavigationDestination(
                            icon: const Icon(Icons.videocam_outlined),
                            selectedIcon: const Icon(Icons.videocam_rounded),
                            label: t('tab_live'),
                          ),
                          NavigationDestination(
                            icon: const Icon(Icons.photo_library_outlined),
                            selectedIcon: const Icon(Icons.photo_library_rounded),
                            label: t('tab_timeline'),
                          ),
                          NavigationDestination(
                            icon: const Icon(Icons.auto_awesome_outlined),
                            selectedIcon: const Icon(Icons.auto_awesome_rounded),
                            label: t('tab_ai'),
                          ),
                          NavigationDestination(
                            icon: const Icon(Icons.tune_rounded),
                            selectedIcon: const Icon(Icons.tune_rounded),
                            label: t('tab_settings'),
                          ),
                        ],
                      ),
              );
            },
          ),
        );
      },
    );
  }
}
