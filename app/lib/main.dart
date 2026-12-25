import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'screens/ai_screen.dart';
import 'screens/live_screen.dart';
import 'screens/mosaic_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/timeline_screen.dart';
import 'services/hub_api.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pt_BR');
  runApp(const C200VisionApp());
}

class C200VisionApp extends StatefulWidget {
  const C200VisionApp({super.key});

  @override
  State<C200VisionApp> createState() => _C200VisionAppState();
}

class _C200VisionAppState extends State<C200VisionApp> {
  final HubApi _api = HubApi();
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _api.init();
  }

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'C200 Vision',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      home: AnimatedBuilder(
        animation: _api,
        builder: (context, _) {
          final isWide = MediaQuery.of(context).size.width >= 900;
          final titles = [
            'Mosaico',
            _api.activeCamera.name,
            'Linha do Tempo',
            'Resumo IA',
            'Configurações',
          ];

          void selectTab(int index) {
            setState(() => _tab = index);
            if (index == 0) _api.fetchCameras();
            if (index == 2) _api.fetchTimeline();
          }

          final pages = [
            MosaicScreen(
              api: _api,
              onEnterCamera: (camId) async {
                await _api.selectCamera(camId);
                setState(() => _tab = 1);
              },
            ),
            LiveScreen(
              api: _api,
              onOpenSettings: () => setState(() => _tab = 4),
              onOpenAi: () => setState(() => _tab = 3),
            ),
            TimelineScreen(api: _api),
            AiScreen(api: _api, onOpenSettings: () => setState(() => _tab = 4)),
            SettingsScreen(api: _api),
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
                  Text(titles[_tab]),
                ],
              ),
              actions: [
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
                            .withValues(alpha: 0.5),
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
                          _api.status.online ? 'Conectada' : 'Modo Demo',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: _api.status.online ? AppTheme.mint : AppTheme.amber,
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
                        backgroundColor: const Color(0xFF0E1529),
                        indicatorColor: AppTheme.cyan.withValues(alpha: 0.18),
                        labelType: NavigationRailLabelType.all,
                        destinations: const [
                          NavigationRailDestination(
                            icon: Icon(Icons.grid_view_outlined),
                            selectedIcon: Icon(Icons.grid_view_rounded),
                            label: Text('Mosaico'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.videocam_outlined),
                            selectedIcon: Icon(Icons.videocam_rounded),
                            label: Text('Ao Vivo'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.photo_library_outlined),
                            selectedIcon: Icon(Icons.photo_library_rounded),
                            label: Text('Timeline'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.auto_awesome_outlined),
                            selectedIcon: Icon(Icons.auto_awesome_rounded),
                            label: Text('IA'),
                          ),
                          NavigationRailDestination(
                            icon: Icon(Icons.tune_rounded),
                            selectedIcon: Icon(Icons.tune_rounded),
                            label: Text('Ajustes'),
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
                    destinations: const [
                      NavigationDestination(
                        icon: Icon(Icons.grid_view_outlined),
                        selectedIcon: Icon(Icons.grid_view_rounded),
                        label: 'Mosaico',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.videocam_outlined),
                        selectedIcon: Icon(Icons.videocam_rounded),
                        label: 'Ao Vivo',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.photo_library_outlined),
                        selectedIcon: Icon(Icons.photo_library_rounded),
                        label: 'Timeline',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.auto_awesome_outlined),
                        selectedIcon: Icon(Icons.auto_awesome_rounded),
                        label: 'IA',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.tune_rounded),
                        selectedIcon: Icon(Icons.tune_rounded),
                        label: 'Ajustes',
                      ),
                    ],
                  ),
          );
        },
      ),
    );
  }
}
