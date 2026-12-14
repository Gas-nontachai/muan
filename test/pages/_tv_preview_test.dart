import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muan/src/core/tv_remote.dart';
import 'package:muan/src/pages/tv_remote_page.dart';
import 'package:muan/src/theme/theme.dart';

void main() {
  final link = TvRemoteLink.instance;
  final calls = <String>[];
  var allowed = true;

  setUp(() {
    calls.clear();
    allowed = true;
    link.isTv = false;
    link.connected = false;
    link.permissionDenied = false;
    link.error = null;
    link.devices = [];
    link.host = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(TvRemoteLink.channel, (call) async {
          calls.add(call.method);
          if (call.method == 'permission') return allowed;
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(TvRemoteLink.channel, null);
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.reset();
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(theme: buildTheme(), home: const TvRemotePage()),
    );
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  testWidgets('search becomes empty and supports retry', (tester) async {
    await open(tester);
    expect(find.text('กำลังค้นหา TV'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    expect(find.text('ไม่พบ TV'), findsOneWidget);
    expect(find.text('ลองตรวจสอบ'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'ค้นหาอีกครั้ง'));
    await tester.pump();
    expect(find.text('กำลังค้นหา TV'), findsOneWidget);
    expect(calls.where((method) => method == 'discover'), hasLength(2));
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('found TV is primary and IP entry is collapsed', (tester) async {
    link.devices = [
      {'name': 'Muan MiTV-MOSR4', 'host': '192.168.1.40', 'port': 47831},
    ];
    await open(tester);
    expect(find.text('Muan MiTV-MOSR4'), findsOneWidget);
    expect(find.text('1 เครื่อง'), findsOneWidget);
    await tester.runAsync(() async {
      final loader = FontLoader('Kanit')..addFont(rootBundle.load('assets/fonts/Kanit-Regular.ttf'));
      await loader.load();
    });
    await tester.pump(const Duration(milliseconds: 100));
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await tester.runAsync(() => File('/tmp/muan-tv-found.png').writeAsBytes(bytes!.buffer.asUint8List()));
    image.dispose();

    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('เชื่อมต่อด้วย IP ด้วยตนเอง'));
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '147159');
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'เชื่อมต่อ'));
    await tester.tap(find.widgetWithText(FilledButton, 'เชื่อมต่อ'));
    await tester.pump();
    expect(find.text('กรุณากรอก IP ของ TV ให้ถูกต้อง'), findsOneWidget);
    expect(calls, isNot(contains('connect')));
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('permission denial offers Settings and does not search', (
    tester,
  ) async {
    allowed = false;
    await open(tester);
    expect(find.text('อนุญาตเพื่อค้นหา TV'), findsOneWidget);
    await tester.tap(find.text('เปิดการตั้งค่าสิทธิ์'));
    await tester.pump();
    expect(calls, contains('openSettings'));
    expect(calls, isNot(contains('discover')));
    expect(tester.takeException(), isNull);
    await close(tester);
  });
}
