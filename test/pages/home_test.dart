import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muan/main.dart';
import 'package:muan/src/core/catalog.dart';
import 'package:muan/src/core/settings.dart';
import 'package:muan/src/pages/browser_page.dart';
import 'package:muan/src/pages/home_page.dart';
import 'package:muan/src/pages/search_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Routes extends NavigatorObserver {
  Route<dynamic>? last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    last = route;
  }
}

void main() {
  testWidgets('Explore filters sites by category without changing search', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final catalog = Catalog.parse(
      File('assets/catalog/websites.json').readAsStringSync(),
    );
    final settings = await SiteSettings.load();
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(catalog: catalog, settings: settings),
      ),
    );
    await tester.pumpAndSettle();
    final category = catalog.sites.first.categories.first;
    await tester.tap(find.widgetWithText(ChoiceChip, category));
    await tester.pumpAndSettle();
    for (final site in catalog.sites.where(
      (s) => !s.categories.contains(category),
    )) {
      expect(find.byKey(ValueKey('site-${site.id}')), findsNothing);
    }
    expect(find.byKey(const ValueKey('unified-search')), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'ทั้งหมด'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('clear resets only the current tab and keeps input focused', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final catalog = Catalog.parse(
      File('assets/catalog/websites.json').readAsStringSync(),
    );
    final settings = await SiteSettings.load();
    await tester.pumpWidget(MainApp(catalog: catalog, settings: settings));
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('unified-search'));
    final clear = find.byTooltip('ล้างข้อความ');
    expect(clear, findsNothing);
    await tester.enterText(input, 'Explore query');
    await tester.pump();
    expect(clear, findsOneWidget);
    for (final tab in ['Favorites', 'History']) {
      final noMatches = tab == 'Favorites'
          ? 'ไม่พบรายการที่ตรงกัน'
          : 'ไม่พบประวัติที่ตรงกัน';
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      expect(clear, findsNothing);
      await tester.enterText(input, 'missing');
      await tester.pump();
      expect(find.text(noMatches), findsWidgets);
      await tester.tap(clear);
      await tester.pump();
      final field = tester.widget<TextField>(input);
      expect(field.controller!.text, isEmpty);
      expect(field.focusNode!.hasFocus, isTrue);
      expect(clear, findsNothing);
      expect(find.text(noMatches), findsNothing);
    }
    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, 'Explore query');
    await tester.tap(clear);
    await tester.pump();
    expect(clear, findsNothing);
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Explore submits links or searches only after explicit submit', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final catalog = Catalog.parse(
      File('assets/catalog/websites.json').readAsStringSync(),
    );
    final settings = await SiteSettings.load();
    final routes = _Routes();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [routes],
        home: HomePage(catalog: catalog, settings: settings),
      ),
    );
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('unified-search'));
    expect(find.text('ค้นหาหรือวางลิงก์'), findsOneWidget);
    final homeRoute = routes.last;
    for (final query in ['', '   ']) {
      await tester.enterText(input, query);
      tester.widget<TextField>(input).onSubmitted!(query);
      expect(routes.last, same(homeRoute));
    }
    for (final entry in {
      'https://youtu.be/abc?t=42': 'https://www.youtube.com/watch?t=42&v=abc',
      'http://example.org/article': 'https://example.org/article',
      'ดู https://example.org/first https://example.org/second':
          'https://example.org/first',
      'แมว': null,
      'https://user@example.org': null,
    }.entries) {
      final previous = routes.last;
      await tester.enterText(input, entry.key);
      await tester.pump();
      expect(routes.last, same(previous));
      tester.widget<TextField>(input).onSubmitted!(entry.key);
      final route = routes.last! as MaterialPageRoute;
      final page = route.builder(tester.element(input));
      if (entry.value == null) {
        expect(page, isA<SearchPage>());
        expect((page as SearchPage).query, entry.key);
      } else {
        expect(page, isA<BrowserPage>());
        final browser = page as BrowserPage;
        expect(browser.initialUrl.toString(), entry.value);
        expect(
          browser.site.id,
          entry.value!.contains('youtube.com') ? 'youtube' : 'google',
        );
      }
      // Inspect navigation without mounting a native WebView in this test.
      route.navigator!.pop();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller!.text, entry.key);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('typing Explore query keeps website images and restores query', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final catalog = Catalog.parse(
      File('assets/catalog/websites.json').readAsStringSync(),
    );
    SharedPreferences.setMockInitialValues({
      'site_favicon_${catalog.sites.first.id}': base64Encode(
        File('assets/icon/app_icon.png').readAsBytesSync(),
      ),
    });
    final settings = await SiteSettings.load();
    await tester.pumpWidget(MainApp(catalog: catalog, settings: settings));
    await tester.pumpAndSettle();
    final favicon = find.descendant(
      of: find.byKey(ValueKey('site-${catalog.sites.first.id}')),
      matching: find.byType(Image),
    );
    final provider = tester.widget<Image>(favicon).image;
    for (final query in ['a', 'ab', 'abc']) {
      await tester.enterText(
        find.byKey(const ValueKey('unified-search')),
        query,
      );
      await tester.pump();
      expect(
        tester.widget<Image>(favicon).image,
        same(provider),
        reason: 'Typing a query must not reload website images',
      );
    }
    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('unified-search')),
      'missing',
    );
    await tester.pump();
    expect(find.text('ไม่พบรายการที่ตรงกัน'), findsWidgets);
    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('unified-search')))
          .controller!
          .text,
      'abc',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('home renders all configured sites', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    SharedPreferences.setMockInitialValues({});
    final catalog = Catalog.parse(
      File('assets/catalog/websites.json').readAsStringSync(),
    );
    final settings = await SiteSettings.load();
    await tester.pumpWidget(MainApp(catalog: catalog, settings: settings));
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, 'Muan');
    for (final name in ['SerieDay', '037HDD', 'GoSeries4K', 'AnimeRuka']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('unified-search')), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Favorites'), findsOneWidget);
    expect(find.text('Explore'), findsOneWidget);
    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(find.text('ยังไม่มีรายการโปรด'), findsOneWidget);
    expect(find.text('ค้นหาในรายการบันทึก'), findsOneWidget);
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
