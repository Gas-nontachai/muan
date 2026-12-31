import 'dart:io';

import '../support/fake_pull_to_refresh.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:muan/src/core/media_playback.dart';
import 'package:muan/src/core/ad_blocking.dart';
import 'package:muan/src/core/catalog.dart';
import 'package:muan/src/core/settings.dart';
import 'package:muan/src/core/tv_remote.dart';
import 'package:muan/src/pages/browser_page.dart';
import 'package:muan/src/pages/tv_remote_page.dart';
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
  bool created = false;
  bool disposed = false;
  @override
  Widget build(BuildContext context) {
    if (!created) {
      created = true;
      final controller = controllerFromPlatform<InAppWebViewController>(
        _Controller(),
      );
      params.onWebViewCreated?.call(controller);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => params.onProgressChanged?.call(controller, 100),
      );
    }
    return const SizedBox(key: ValueKey('source-webview'));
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
  _Controller()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 1),
      );
  @override
  Future<WebUri?> getUrl() async =>
      WebUri('https://www.037-hdd.com/movie-test/');
  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {}
}

class _StartingEngine extends AdGuardEngine {
  Completer<bool> initialization = Completer<bool>();
  int retries = 0;
  int requests = 0;
  @override
  Future<bool> ensureReady() => initialization.future;
  @override
  Future<bool> retry() {
    retries++;
    initialization = Completer<bool>();
    return initialization.future;
  }

  @override
  Future<Map<String, dynamic>?> evaluateRequest(
    Map<String, Object?> context,
  ) async {
    requests++;
    return {'block': true};
  }

  @override
  Future<Map<String, dynamic>?> getPageRules(
    Map<String, Object?> context,
  ) async => {'css': [], 'extended': [], 'scripts': []};
}

void main() {
  for (final action in ['cancel', 'retry', 'continue']) {
    testWidgets(
      'AdGuard startup supports $action without opening an unprotected page automatically',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final settings = await SiteSettings.load();
        final engine = _StartingEngine();
        final platform = _WebPlatform();
        final previous = InAppWebViewPlatform.instance;
        InAppWebViewPlatform.instance = platform;
        addTearDown(() {
          if (previous != null) InAppWebViewPlatform.instance = previous;
        });
        final catalog = Catalog.parse(
          File('assets/catalog/websites.json').readAsStringSync(),
        );
        await tester.runAsync(
          () => Future.wait([
            rootBundle.loadString('assets/runtime/rule_runtime.js'),
            rootBundle.loadString('assets/runtime/media_runtime.js'),
            rootBundle.loadString('assets/adguard/page.js'),
          ]),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => BrowserPage(
                      site: catalog.sites.first,
                      catalog: catalog,
                      settings: settings,
                      adGuardEngine: engine,
                    ),
                  ),
                ),
                child: const Text('Open test site'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open test site'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 350));
        expect(platform.views, isEmpty);
        expect(find.textContaining('จะเปิดเว็บให้อัตโนมัติ'), findsOneWidget);
        if (action == 'cancel') {
          await tester.tap(find.text('กลับ'));
          engine.initialization.complete(true);
          await tester.pumpAndSettle();
        } else {
          engine.initialization.complete(false);
          await tester.pumpAndSettle();
          expect(platform.views, isEmpty);
          expect(find.textContaining('ยังไม่ได้เปิดเว็บไซต์'), findsOneWidget);
          if (action == 'retry') {
            await tester.tap(find.text('ลองอีกครั้ง'));
            await tester.pump();
            expect(engine.retries, 1);
            expect(platform.views, isEmpty);
            engine.initialization.complete(true);
          } else {
            await tester.tap(find.text('เปิดด้วยกฎเฉพาะเว็บ (ไม่มี AdGuard)'));
          }
        }
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }
        expect(platform.views.length, action == 'cancel' ? 0 : 1);
        if (action != 'cancel') {
          expect(
            platform.views.single.params.initialUserScripts!.length,
            action == 'retry' ? 2 : 1,
          );
          final rules = platform.views.single.params.initialUserScripts!.last;
          expect(rules.source, contains('window.__mvMedia'));
          expect(rules.forMainFrameOnly, false);
          expect(
            rules.injectionTime,
            UserScriptInjectionTime.AT_DOCUMENT_START,
          );
          expect(settings.blockAdsEnabled, true);
          if (action == 'continue') {
            engine.state.value = AdGuardState.ready;
            final view = platform.views.single;
            final controller = view
                .controllerFromPlatform<InAppWebViewController>(_Controller());
            final response = await view.params.shouldInterceptRequest!(
              controller,
              WebResourceRequest(url: WebUri('https://ads.example/ad.js')),
            );
            expect(response, isNull);
            expect(engine.requests, 0);
            await tester.pump();
            expect(platform.views, hasLength(1));
          }
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  for (final (connection, accepted) in [
    ('connected', true),
    ('connected', false),
    ('reconnect', true),
    ('reconnect', false),
    ('pair', true),
    ('cancel', false),
  ]) {
    testWidgets(
      'source WebView is disposed only after TV accepts page ($connection, $accepted)',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues({'block_ads_enabled': false});
        final mediaCalls = <String>[];
        final opened = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MediaPlayback.channel, (call) async {
              mediaCalls.add(call.method);
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(MediaPlayback.channel, null),
        );
        final platform = _WebPlatform();
        final previous = InAppWebViewPlatform.instance;
        InAppWebViewPlatform.instance = platform;
        final link = TvRemoteLink.instance
          ..isTv = false
          ..connected = connection == 'connected'
          ..devices = [
            {'name': 'Living room TV', 'host': '192.168.1.40', 'port': 47831},
          ];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteLink.channel, (call) async {
              if (call.method == 'permission') return true;
              if (call.method == 'connect') {
                final pairing = (call.arguments as Map)['pairing'] == true;
                if (connection == 'pair' && !pairing) {
                  throw PlatformException(code: 'pairing_required');
                }
                return {'paired': !pairing, 'fingerprint': 'ABCDEF123456'};
              }
              if (call.method == 'send') {
                final command = (call.arguments as Map)['command'] as Map;
                if (command['action'] == 'open') {
                  opened.add(command['url'] as String);
                  if (!accepted) throw PlatformException(code: 'remote');
                }
                return {
                  'loadState': 'loading',
                  'browser': true,
                  'cursor': true,
                };
              }
              return null;
            });
        addTearDown(() {
          link.connected = false;
          link.browserOpen = false;
          link.devices = [];
          if (previous != null) InAppWebViewPlatform.instance = previous;
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(TvRemoteLink.channel, null);
        });
        await tester.runAsync(
          () => Future.wait([
            rootBundle.loadString('assets/runtime/rule_runtime.js'),
            rootBundle.loadString('assets/runtime/media_runtime.js'),
          ]),
        );
        final catalog = Catalog.parse(
          File('assets/catalog/websites.json').readAsStringSync(),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: BrowserPage(
              site: catalog.sites[1],
              catalog: catalog,
              settings: await SiteSettings.load(),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
        expect(platform.views, hasLength(1));
        await tester.tap(find.byTooltip('เครื่องมือเว็บ'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('เปิดบน TV'));
        await tester.pumpAndSettle();
        State? picker;
        if (connection == 'cancel') {
          await tester.pageBack();
          await tester.pumpAndSettle();
        } else if (connection != 'connected') {
          picker = tester.state(find.byType(TvRemotePage));
          await tester.tap(find.text('Living room TV'));
          if (connection == 'pair') {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            await tester.enterText(find.byType(TextField), '123456');
            await tester.tap(find.text('ส่งรหัส'));
          }
          await tester.pumpAndSettle();
        }
        expect(
          opened,
          connection == 'cancel' ? [] : ['https://www.037-hdd.com/movie-test/'],
        );
        expect(platform.views.first.disposed, accepted);
        expect(mediaCalls.contains("detach"), accepted);
        if (accepted) {
          expect(find.byType(TvRemotePage), findsOneWidget);
          if (picker != null) {
            expect(tester.state(find.byType(TvRemotePage)), same(picker));
          }
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(
            find.text('เปิดบน TV แล้ว หยุดเล่นบนมือถือแล้ว'),
            findsOneWidget,
          );
          await tester.tap(find.text('เปิดหน้านี้บนมือถืออีกครั้ง'));
          await tester.pumpAndSettle();
          expect(platform.views, hasLength(2));
          expect(
            platform.views.last.params.initialUrlRequest!.url.toString(),
            'https://www.037-hdd.com/movie-test/',
          );
        } else {
          expect(find.byKey(const ValueKey('source-webview')), findsOneWidget);
          expect(find.byType(TvRemotePage), findsNothing);
        }
        await link.disconnect();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  testWidgets(
    'touchpad sends movement before click with finite normalized coordinates',
    (tester) async {
      final link = TvRemoteLink.instance
        ..isTv = false
        ..connected = true
        ..browserOpen = true
        ..cursor = true;
      final commands = <Map>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(TvRemoteLink.channel, (call) async {
            if (call.method == 'send') {
              commands.add((call.arguments as Map)['command'] as Map);
              return {'loadState': 'loaded', 'browser': true, 'cursor': true};
            }
            return null;
          });
      addTearDown(() {
        link.connected = false;
        link.browserOpen = false;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(TvRemoteLink.channel, null);
      });
      await tester.pumpWidget(const MaterialApp(home: TvRemotePage()));
      await tester.pumpAndSettle();
      final pad = find.byKey(const ValueKey('tv-touchpad'));
      await tester.drag(pad, const Offset(50, 30));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(pad);
      await tester.pumpAndSettle();
      final move = commands.indexWhere((c) => c['action'] == 'move');
      final click = commands.indexWhere((c) => c['action'] == 'ok');
      expect(move, greaterThanOrEqualTo(0));
      expect(click, greaterThan(move));
      expect((commands[move]['dx'] as num).isFinite, true);
      expect((commands[move]['dy'] as num).abs(), lessThanOrEqualTo(1));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
