import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/library_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/tools_screen.dart';
import 'services/backend_api.dart';
import 'utils/file_helpers.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyPdfApp());
}

class MyPdfApp extends StatelessWidget {
  const MyPdfApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MyPDF',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.indigo,
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.indigo,
        brightness: Brightness.dark,
      ),
      home: const _HomeShell(),
    );
  }
}

class _HomeShell extends StatefulWidget {
  const _HomeShell();

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> {
  final BackendApi _api = BackendApi();
  final GlobalKey<LibraryScreenState> _libraryKey = GlobalKey<LibraryScreenState>();
  final GlobalKey<ToolsScreenState> _toolsKey = GlobalKey<ToolsScreenState>();
  StreamSubscription<List<SharedMediaFile>>? _intentSub;
  int _index = 0;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _initSharingIntent();
  }

  @override
  void dispose() {
    _intentSub?.cancel();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    _api.baseUrl = prefs.getString('backend_url') ?? 'https://pdflovesme.dhyey.cc';
    _api.ownerUsername = prefs.getString('owner_username') ?? 'local';
    if (mounted) setState(() => _ready = true);
  }

  void _initSharingIntent() {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    _intentSub = ReceiveSharingIntent.instance.getMediaStream().listen(_handleSharedFiles);
    ReceiveSharingIntent.instance.getInitialMedia().then((files) {
      if (files.isNotEmpty) {
        _handleSharedFiles(files);
        ReceiveSharingIntent.instance.reset();
      }
    });
  }

  Future<void> _handleSharedFiles(List<SharedMediaFile> files) async {
    if (files.isEmpty || !mounted) return;
    final first = files.first;
    final f = File(first.path);
    if (!await f.exists()) return;
    final bytes = await f.readAsBytes();
    final name = f.uri.pathSegments.isNotEmpty ? f.uri.pathSegments.last : 'shared.pdf';
    if (!mounted) return;
    await showPdfResultSheet(
      context,
      pdfBytes: bytes,
      filename: name,
      api: _api,
      onSavedToLibrary: () => _libraryKey.currentState?.refresh(),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final pages = [
      LibraryScreen(
        key: _libraryKey,
        api: _api,
        onOpenQuickWidget: () => _toolsKey.currentState?.openStarredQuickWidget(),
      ),
      ToolsScreen(
        key: _toolsKey,
        api: _api,
        onLibraryChanged: () => _libraryKey.currentState?.refresh(),
      ),
      SettingsScreen(
        api: _api,
        onSettingsSaved: () => _libraryKey.currentState?.refresh(),
      ),
    ];

    final isWide = MediaQuery.sizeOf(context).width >= 720;

    if (isWide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: (i) => setState(() => _index = i),
              labelType: NavigationRailLabelType.all,
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.folder_outlined),
                  selectedIcon: Icon(Icons.folder),
                  label: Text('Library'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.build_outlined),
                  selectedIcon: Icon(Icons.build),
                  label: Text('PDF Studio'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: Text('Settings'),
                ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: IndexedStack(index: _index, children: pages)),
          ],
        ),
      );
    }

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder),
            label: 'Library',
          ),
          NavigationDestination(
            icon: Icon(Icons.build_outlined),
            selectedIcon: Icon(Icons.build),
            label: 'PDF Studio',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
