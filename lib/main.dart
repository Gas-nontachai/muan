import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter/services.dart';

import 'src/core/catalog.dart';
import 'src/core/ad_blocking.dart';
import 'src/core/settings.dart';
import 'src/core/shared_links.dart';
import 'src/core/app_shortcuts.dart';
import 'src/core/tv_remote.dart';
import 'src/pages/home_page.dart';
import 'src/pages/site_navigation.dart';
import 'src/theme/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (const bool.fromEnvironment('TV_PERF') &&
      !kReleaseMode &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android) {
    await InAppWebViewController.setWebContentsDebuggingEnabled(true);
  }
  final catalog = await Catalog.load();
  final settings = await SiteSettings.load();
  await TvRemoteLink.instance.initialize();
  runApp(MainApp(catalog: catalog, settings: settings));
}

class MainApp extends StatefulWidget {
  const MainApp({super.key, required this.catalog, required this.settings});
  final Catalog catalog;
  final SiteSettings settings;

  @override
  State<MainApp> createState() => _MainAppState();
}

class _MainAppState extends State<MainApp> {
  final link = TvRemoteLink.instance;
  final _homeKey = GlobalKey<HomePageState>();
  DialogRoute<void>? _pairingPrompt;
  String? _pairingPromptId;
  late final ShortcutNavigator _shortcutNavigator;
  late final AppShortcuts _shortcuts;
  late final SharedLinks _sharedLinks;

  @override
  void initState() {
    super.initState();
    _shortcutNavigator = ShortcutNavigator(
      catalog: widget.catalog,
      settings: widget.settings,
      showFavorites: () => _homeKey.currentState?.showFavorites(),
    );
    _shortcuts = AppShortcuts(
      catalog: widget.catalog,
      usage: widget.settings.websiteUsage,
      enabled: supportsAppShortcuts,
      onAction: (action) => unawaited(_shortcutNavigator.handle(action)),
    );
    _sharedLinks = SharedLinks(onText: _openSharedText);
    unawaited(_shortcuts.initialize());
    link.onCommand = _command;
    link.onPairRequest = _approve;
    link.onShowPairingPrompt = _showPairingPrompt;
    link.onClosePairingPrompt = _closePairingPrompt;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _shortcutNavigator.ready();
      unawaited(_sharedLinks.initialize());
      if (mounted && widget.settings.blockAdsEnabled) {
        unawaited(AdGuardEngine.instance.ensureReady());
      }
    });
  }

  @override
  void dispose() {
    _sharedLinks.dispose();
    _shortcuts.dispose();
    _shortcutNavigator.dispose();
    link.onCommand = null;
    link.onPairRequest = null;
    link.onShowPairingPrompt = null;
    link.onClosePairingPrompt = null;
    super.dispose();
  }

  Future<void> _openSharedText(String text) async {
    if (!mounted) return;
    final nav = link.navigatorKey.currentState;
    if (nav == null) return;
    final uri = sharedLink(text);
    if (uri == null) {
      ScaffoldMessenger.of(nav.context).showSnackBar(
        const SnackBar(
          content: Text('ไม่พบลิงก์ HTTPS ที่เปิดได้ในข้อความนี้'),
        ),
      );
      return;
    }
    final site =
        widget.catalog.sites
            .where((s) => s.hosts.contains(uri.host))
            .firstOrNull ??
        widget.catalog.sites.firstWhere((s) => s.id == 'google');
    nav.popUntil((route) => route.isFirst);
    recordSiteOpen(site, widget.settings);
    nav.push(
      siteRoute(
        site: site,
        catalog: widget.catalog,
        settings: widget.settings,
        initialUrl: uri,
      ),
    );
    await WidgetsBinding.instance.endOfFrame;
  }

  bool _showPairingPrompt(Map<String, dynamic> data) {
    final nav = link.navigatorKey.currentState;
    final context = link.navigatorKey.currentContext;
    if (nav == null || context == null || _pairingPrompt != null) return false;
    final id = data['id'] as String;
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('จับคู่มือถือกับ TV'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('กรอกรหัสนี้บนมือถือ · รหัสใช้ได้ 2 นาที'),
            Text(
              data['code'] as String,
              style: Theme.of(context).textTheme.displayMedium,
            ),
            Text('เลขยืนยัน: ${data['fingerprint']}'),
          ],
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('ยกเลิก'),
          ),
        ],
      ),
    );
    _pairingPrompt = route;
    _pairingPromptId = id;
    unawaited(
      nav.push(route).then((_) async {
        if (_pairingPrompt != route) return;
        _pairingPrompt = null;
        _pairingPromptId = null;
        await TvRemoteLink.channel.invokeMethod<void>('cancelPairingPrompt', {
          'id': id,
        });
      }),
    );
    return true;
  }

  void _closePairingPrompt(String id) {
    final route = _pairingPrompt;
    if (_pairingPromptId != id || route == null) return;
    _pairingPrompt = null;
    _pairingPromptId = null;
    if (route.isActive) route.navigator?.removeRoute(route);
  }

  Future<bool> _approve(Map<String, dynamic> data) async {
    final context = link.navigatorKey.currentContext;
    if (context == null) return false;
    BuildContext? dialogContext;
    final timeout = Timer(const Duration(seconds: 55), () {
      final context = dialogContext;
      if (context != null &&
          context.mounted &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, false);
      }
    });
    try {
      return await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (context) {
              dialogContext = context;
              return AlertDialog(
                title: Text('อนุญาต ${data['name']} ควบคุม TV?'),
                content: Text(
                  'ตรวจว่าเลขยืนยันบนมือถือคือ ${data['fingerprint']}\nหากเลขไม่ตรงกัน ให้ปฏิเสธ',
                ),
                actions: [
                  TextButton(
                    autofocus: true,
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('ปฏิเสธ'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('เลขตรงกัน · อนุญาต'),
                  ),
                ],
              );
            },
          ) ??
          false;
    } finally {
      timeout.cancel();
    }
  }

  Future<Map<String, dynamic>> _command(Map<String, dynamic> data) async {
    final command = validateRemoteCommand(data, widget.catalog);
    final nav = link.navigatorKey.currentState;
    if (nav == null) throw const FormatException('TV is not ready');
    switch (command['action']) {
      case 'open':
        final uri = Uri.parse(command['url'] as String);
        final site = widget.catalog.sites.firstWhere(
          (s) => s.hosts.contains(uri.host.toLowerCase()),
        );
        await link.input({'action': 'backFullscreen'});
        nav.popUntil((route) => route.isFirst);
        link.loadState = 'loading';
        nav.push(
          siteRoute(
            site: site,
            catalog: widget.catalog,
            settings: widget.settings,
            initialUrl: uri,
          ),
        );
      case 'home':
        await link.input({'action': 'backFullscreen'});
        nav.popUntil((route) => route.isFirst);
        link.loadState = 'idle';
      case 'status':
        break;
      default:
        await link.input(command);
    }
    return {
      'loadState': link.loadState,
      ...?await TvRemoteLink.channel.invokeMapMethod<String, dynamic>(
        'inputState',
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Muan',
      navigatorKey: link.navigatorKey,
      navigatorObservers: [remoteRoutes, _shortcutNavigator],
      shortcuts: {
        ...WidgetsApp.defaultShortcuts,
        const SingleActivator(LogicalKeyboardKey.select):
            const ActivateIntent(),
      },
      theme: buildTheme(isTv: link.isTv),
      home: HomePage(
        key: _homeKey,
        catalog: widget.catalog,
        settings: widget.settings,
      ),
    );
  }
}
