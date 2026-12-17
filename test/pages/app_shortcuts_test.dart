import 'dart:convert';
import 'dart:io';

import '../support/fake_pull_to_refresh.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muan/main.dart';
import 'package:muan/src/core/shared_links.dart';
import 'package:muan/src/core/catalog.dart';
import 'package:muan/src/core/settings.dart';
import 'package:muan/src/core/tv_remote.dart';
import 'package:muan/src/pages/browser_page.dart';
import 'package:muan/src/pages/home_page.dart';
import 'package:muan/src/pages/library_page.dart';
import 'package:muan/src/pages/settings_page.dart';
import 'package:muan/src/pages/site_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _WebPlatform extends InAppWebViewPlatform {
  final views = <_WebView>[];
  FakePullToRefresh? pull;
  @override
  PlatformPullToRefreshController createPlatformPullToRefreshController(
    PlatformPullToRefreshControllerCreationParams params,
  ) {
    return pull = FakePullToRefresh(params);
  }

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) {
    if (views.isNotEmpty && !views.last.disposed) return views.last;
    final view = _WebView(params);
    views.add(view);
    return view;
  }
}

class _WebView extends PlatformInAppWebViewWidget {
  _WebView(super.params) : super.implementation();
  final nativeController = _Controller();
  InAppWebViewController? controller;
  bool disposed = false;
  @override
  Widget build(BuildContext context) {
    if (controller == null) {
      controller = controllerFromPlatform<InAppWebViewController>(
        nativeController,
      );
      params.onWebViewCreated?.call(controller!);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => params.onProgressChanged?.call(controller!, 100),
      );
    }
    return const SizedBox(key: ValueKey('shortcut-webview'));
  }

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      params.controllerFromPlatform!(controller) as T;
  @override
  void dispose() {
    disposed = true;
  }
}

class _Controller extends PlatformInAppWebViewController {
  int reloads = 0;
  @override
  Future<void> reload() async {
    reloads++;
  }

  _Controller()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 1),
      );
  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final catalog = Catalog.parse(
    File('assets/catalog/websites.json').readAsStringSync(),
  );
  late SiteSettings settings;
  late SharedPreferences prefs;
  late ShortcutNavigator shortcuts;
  late _WebPlatform web;
  late GlobalKey<NavigatorState> key;
  late GlobalKey<HomePageState> homeKey;

  setUp(() async {
    TvRemoteLink.instance.isTv = false;
    SharedPreferences.setMockInitialValues({'block_ads_enabled': false});
    prefs = await SharedPreferences.getInstance();
    key = GlobalKey<NavigatorState>();
    homeKey = GlobalKey<HomePageState>();
    web = _WebPlatform();
    InAppWebViewPlatform.instance = web;
  });
  tearDown(() {
    shortcuts.dispose();
  });

  void initialize() {
    settings = SiteSettings(prefs);
    shortcuts = ShortcutNavigator(
      catalog: catalog,
      settings: settings,
      showFavorites: () => homeKey.currentState?.showFavorites(),
    );
  }

  Future<void> mount(WidgetTester tester, {Widget? home}) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(
      () => Future.wait([
        rootBundle.loadString('assets/runtime/rule_runtime.js'),
        rootBundle.loadString('assets/runtime/media_runtime.js'),
      ]),
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        navigatorObservers: [shortcuts, remoteRoutes],
        home:
            home ??
            HomePage(key: homeKey, catalog: catalog, settings: settings),
      ),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
  }

  Future<Map<String, dynamic>> visits() async {
    await settings.websiteUsage.rankedSites(catalog);
    return (jsonDecode(prefs.getString('app_shortcut_usage')!)
            as Map<String, dynamic>)['websiteUsage']
        as Map<String, dynamic>;
  }

  testWidgets('compact browser exposes save sheet and refresh completes', (
    tester,
  ) async {
    initialize();
    await mount(
      tester,
      home: BrowserPage(
        compact: true,
        site: catalog.sites.first,
        catalog: catalog,
        settings: settings,
      ),
    );
    await settle(tester);
    expect(find.byTooltip('Refresh'), findsNothing);
    await tester.tap(find.byTooltip('บันทึกหน้านี้'));
    await tester.pumpAndSettle();
    expect(find.text('รายการโปรด'), findsOneWidget);
    expect(find.text('ดูภายหลัง'), findsOneWidget);
    key.currentState!.pop();
    await tester.pumpAndSettle();
    final view = web.views.last;
    expect(view.params.pullToRefreshController, isNotNull);
    final before = web.pull!.ends;
    web.pull!.onRefresh!();
    await tester.pump();
    expect(view.nativeController.reloads, 1);
    view.params.onProgressChanged!(view.controller!, 100);
    await tester.pump();
    expect(web.pull!.ends, greaterThan(before));
    view.params.onReceivedError!(
      view.controller!,
      WebResourceRequest(
        url: WebUri('https://example.com'),
        isForMainFrame: true,
      ),
      WebResourceError(
        type: WebResourceErrorType.TIMEOUT,
        description: 'timeout',
      ),
    );
    await tester.pump();
    expect(web.pull!.ends, greaterThan(before + 1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('shared links open their site on startup and while running', (
    tester,
  ) async {
    initialize();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? pending = 'ดูคลิป https://youtu.be/abc?t=42';
    messenger.setMockMethodCallHandler(SharedLinks.channel, (_) async {
      final text = pending;
      pending = null;
      return text;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SharedLinks.channel, null),
    );
    await tester.runAsync(
      () => Future.wait([
        rootBundle.loadString('assets/runtime/rule_runtime.js'),
        rootBundle.loadString('assets/runtime/media_runtime.js'),
      ]),
    );
    await tester.pumpWidget(MainApp(catalog: catalog, settings: settings));
    await settle(tester);
    var browser = tester.widget<BrowserPage>(find.byType(BrowserPage));
    expect(browser.site.id, 'youtube');
    expect(browser.initialUrl!.queryParameters, {'t': '42', 'v': 'abc'});
    pending = 'https://example.org/article';
    await messenger.handlePlatformMessage(
      'mv/share',
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('available'),
      ),
      (_) {},
    );
    await settle(tester);
    browser = tester.widget<BrowserPage>(find.byType(BrowserPage));
    expect(browser.site.id, 'google');
    expect(browser.initialUrl.toString(), 'https://example.org/article');
    pending = 'ข้อความไม่มีลิงก์';
    await messenger.handlePlatformMessage(
      'mv/share',
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('available'),
      ),
      (_) {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.text('ไม่พบลิงก์ HTTPS ที่เปิดได้ในข้อความนี้'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'cold action waits for navigation and Favorites reuses its page',
    (tester) async {
      initialize();
      final pending = shortcuts.handle('action:favorites');
      await mount(tester);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0,
      );
      shortcuts.ready();
      await settle(tester);
      await pending;
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );
      expect(key.currentState!.canPop(), isFalse);
      expect(find.text('ยังไม่มีรายการโปรด'), findsOneWidget);
      final original = tester.state<LibraryPageState>(find.byType(LibraryPage));
      await tester.tap(find.text('ดูภายหลัง'));
      await tester.pumpAndSettle();
      expect(find.text('ยังไม่มีรายการดูภายหลัง'), findsOneWidget);
      final warm = shortcuts.handle('action:favorites');
      await settle(tester);
      await warm;
      expect(tester.state(find.byType(LibraryPage)), same(original));
      expect(find.text('ยังไม่มีรายการโปรด'), findsOneWidget);
      expect(await visits(), isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'website actions reuse the WebView, count taps, and ignore page loads',
    (tester) async {
      initialize();
      await mount(tester);
      shortcuts.ready();
      final site = catalog.sites.first;
      final cold = shortcuts.handle('website:${site.id}');
      await settle(tester);
      await cold;
      expect(find.byType(BrowserPage), findsOneWidget);
      expect(web.views, hasLength(1));
      final state = tester.state(find.byType(BrowserPage));
      final view = web.views.single;
      for (final path in ['', '/redirect', '/movie']) {
        view.params.onLoadStart!(
          view.controller!,
          WebUri.uri(site.url.resolve(path)),
        );
      }
      await tester.pump();
      expect((await visits())[site.id]['dailyVisits'].values.single, 1);
      key.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Overlay')),
        ),
      );
      await tester.pumpAndSettle();
      final warm = shortcuts.handle('website:${site.id}');
      await settle(tester);
      await warm;
      expect(tester.state(find.byType(BrowserPage)), same(state));
      expect(web.views, hasLength(1));
      expect((await visits())[site.id]['dailyVisits'].values.single, 2);
      final invalid = shortcuts.handle('website:removed-site');
      await settle(tester);
      await invalid;
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.byType(BrowserPage), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Home and Favorites count; watch later and default openings do not',
    (tester) async {
      initialize();
      await mount(
        tester,
        home: HomePage(key: homeKey, catalog: catalog, settings: settings),
      );
      shortcuts.ready();
      final site = catalog.sites.first;
      await tester.tap(find.byKey(ValueKey('site-${site.id}')));
      await settle(tester);
      expect((await visits())[site.id]['dailyVisits'].values.single, 1);
      key.currentState!.pop();
      await tester.pumpAndSettle();
      await settings.browsing.toggleSavedPage(
        site,
        site.url,
        'Favorite test',
        'favorite',
      );
      await settings.browsing.toggleSavedPage(
        site,
        site.url,
        'Later test',
        'watchLater',
      );
      final action = shortcuts.handle('action:favorites');
      await settle(tester);
      await action;
      await tester.tap(find.text('Favorite test'));
      await settle(tester);
      expect((await visits())[site.id]['dailyVisits'].values.single, 2);
      key.currentState!.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('ดูภายหลัง').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Later test'));
      await settle(tester);
      expect((await visits())[site.id]['dailyVisits'].values.single, 2);
      key.currentState!.popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      openSite(
        key.currentContext!,
        site: site,
        catalog: catalog,
        settings: settings,
      );
      await settle(tester);
      expect((await visits())[site.id]['dailyVisits'].values.single, 2);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('reset requires confirmation and preserves browsing data', (
    tester,
  ) async {
    initialize();
    await mount(
      tester,
      home: SettingsPage(catalog: catalog, settings: settings),
    );
    await settings.websiteUsage.recordVisit(catalog.sites.first);
    await prefs.setString('browse_history', 'preserved');
    final reset = find.byKey(const ValueKey('reset-shortcut-usage'));
    await tester.scrollUntilVisible(reset, 300);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ยกเลิก'));
    await tester.pumpAndSettle();
    expect(await visits(), isNotEmpty);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ล้างสถิติ'));
    await tester.pumpAndSettle();
    expect(await visits(), isEmpty);
    expect(prefs.getString('browse_history'), 'preserved');
    expect(find.text('ล้างสถิติทางลัดแล้ว'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
