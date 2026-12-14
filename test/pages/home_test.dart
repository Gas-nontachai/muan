import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muan/main.dart';
import 'package:muan/src/core/catalog.dart';
import 'package:muan/src/core/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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
