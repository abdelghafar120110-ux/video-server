import 'package:material_ui/material_ui.dart';

import 'models/media_models.dart';
import 'screens/history_screen.dart';
import 'screens/home_screen.dart';
import 'screens/settings_screen.dart';
import 'services/api_service.dart';
import 'services/native_bridge.dart';
import 'services/storage_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VideoDownloaderApp());
}

class VideoDownloaderApp extends StatelessWidget {
  const VideoDownloaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    final baseScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF7C3AED),
      brightness: Brightness.dark,
      surface: const Color(0xFF0B0E17),
    );

    return MaterialApp(
      title: 'محمل الفيديوهات',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: baseScheme,
        scaffoldBackgroundColor: const Color(0xFF0B0E17),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0B0E17),
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: const Color(0xFF101524),
          indicatorColor: const Color(0xFF7C3AED).withValues(alpha: 0.28),
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              fontSize: 12,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w700
                  : FontWeight.w500,
              color: states.contains(WidgetState.selected)
                  ? Colors.white
                  : Colors.white60,
            ),
          ),
        ),
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const RootShell(),
    );
  }
}

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  final StorageService _storage = StorageService();
  final ApiService _apiService = ApiService();

  int _tabIndex = 0;
  String _serverUrl = StorageService.defaultServerUrl;
  List<HistoryItem> _history = [];
  String? _sharedText;

  @override
  void initState() {
    super.initState();
    _initData();
    NativeBridge.listenForSharedText((text) {
      if (!mounted) return;
      setState(() {
        _sharedText = text;
        _tabIndex = 0;
      });
    });
  }

  Future<void> _initData() async {
    final url = await _storage.getServerUrl();
    final history = await _storage.loadHistory();
    final initialShared = await NativeBridge.getInitialSharedText();
    if (!mounted) return;
    setState(() {
      _serverUrl = url;
      _history = history;
      if (initialShared != null && initialShared.isNotEmpty) {
        _sharedText = initialShared;
        _tabIndex = 0;
      }
    });
  }

  Future<void> _onDownloadSaved(HistoryItem item) async {
    final updated = [item, ..._history];
    setState(() => _history = updated);
    await _storage.saveHistory(updated);
  }

  Future<void> _onDeleteHistoryItem(HistoryItem item) async {
    final updated = _history.where((e) => e.id != item.id).toList();
    setState(() => _history = updated);
    await _storage.saveHistory(updated);
  }

  Future<void> _onClearHistory() async {
    setState(() => _history = []);
    await _storage.saveHistory([]);
  }

  Future<String> _onSaveServerUrl(String url) async {
    final saved = await _storage.setServerUrl(url);
    if (mounted) {
      setState(() => _serverUrl = saved);
    }
    return saved;
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(
        serverUrl: _serverUrl,
        apiService: _apiService,
        onDownloadSaved: _onDownloadSaved,
        onOpenSettings: () => setState(() => _tabIndex = 2),
        incomingSharedText: _sharedText,
        onSharedTextConsumed: () {
          if (_sharedText != null) {
            setState(() => _sharedText = null);
          }
        },
      ),
      HistoryScreen(
        items: _history,
        onDeleteItem: _onDeleteHistoryItem,
        onClearAll: _onClearHistory,
      ),
      SettingsScreen(
        currentServerUrl: _serverUrl,
        apiService: _apiService,
        onSaveServerUrl: _onSaveServerUrl,
      ),
    ];

    return Scaffold(
      body: IndexedStack(index: _tabIndex, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.download_outlined),
            selectedIcon: Icon(Icons.download_rounded),
            label: 'تحميل',
          ),
          NavigationDestination(
            icon: Icon(Icons.history_outlined),
            selectedIcon: Icon(Icons.history_rounded),
            label: 'السجل',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'الإعدادات',
          ),
        ],
      ),
    );
  }
}
