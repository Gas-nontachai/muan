import 'dart:convert';
import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muan/src/core/updates.dart';

Map<String, dynamic> release(String version) => {
  'tag_name': 'v$version',
  'assets': [
    {
      'name': 'Muan-v$version.apk',
      'browser_download_url': 'https://example.com/app.apk',
    },
  ],
};

class FailingClient extends Fake implements HttpClient {
  bool closed = false;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      throw const SocketException('offline');
  @override
  void close({bool force = false}) => closed = true;
}

class DownloadResponse extends Stream<List<int>> implements HttpClientResponse {
  DownloadResponse(
    this.chunks, {
    this.contentLength = 4,
    this.statusCode = 200,
  });
  final List<List<int>> chunks;
  @override
  final int contentLength;
  @override
  final int statusCode;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.fromIterable(chunks).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class DownloadRequest extends Fake implements HttpClientRequest {
  DownloadRequest(this.response);
  final HttpClientResponse response;
  @override
  Future<HttpClientResponse> close() async => response;
}

class DownloadClient extends Fake implements HttpClient {
  DownloadClient(this.response);
  final HttpClientResponse response;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => DownloadRequest(response);
}

class ReleaseRequest extends DownloadRequest {
  ReleaseRequest(super.response);
  @override
  HttpHeaders get headers => TestHeaders();
}

class TestHeaders extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class ReleaseClient extends Fake implements HttpClient {
  ReleaseClient(this.latest, this.history);
  final Map<String, dynamic> latest;
  final List<dynamic>? history;
  bool closed = false;
  final paths = <String>[];

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    paths.add(url.path);
    if (!url.path.endsWith('/latest') && history == null) {
      throw const SocketException('history unavailable');
    }
    return ReleaseRequest(
      DownloadResponse([
        utf8.encode(
          jsonEncode(url.path.endsWith('/latest') ? latest : history),
        ),
      ]),
    );
  }

  @override
  void close({bool force = false}) => closed = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final apkUrl = Uri.parse(
    'https://github.com/Gas-nontachai/muan/releases/download/v1.0.1/Muan-v1.0.1.apk',
  );

  test('extracts changes without marketing, images or installation copy', () {
    expect(releaseChangesText(null), '');
    expect(releaseChangesText('Only marketing copy'), '');
    expect(
      releaseChangesText(
        "## What's New\n### Fixed\n- **Playback** [fix](https://example.com).\n\n## Installation\nInstall this.",
      ),
      'Fixed\n- Playback fix.',
    );
    expect(releaseChangesText("## What's new\n- At the end."), '- At the end.');
    expect(
      releaseChangesText(
        'Hero\n<!-- muan:changes:start -->\n- New player\n![image](https://example.com/a.png)\n<!-- muan:changes:end -->\nDownload',
      ),
      '- New player',
    );
  });

  test('aggregates only skipped stable versions, numerically newest first', () {
    final notes = collectReleaseChanges(
      [
        {...release('1.9.0'), 'body': "## What's new\n- Old fix"},
        release('1.8.0'),
        release('1.10.0'),
        release('1.11.0'),
        release('1.9.0'),
        {...release('1.9.1'), 'prerelease': true},
        {...release('1.9.2'), 'draft': true},
        {'tag_name': 'v1.10.0-beta'},
        {'tag_name': 'invalid'},
      ],
      '1.8.0',
      'v1.10.0',
    );
    expect(notes.map((n) => n.tag), ['v1.10.0', 'v1.9.0']);
    expect(notes.last.text, '- Old fix');
    expect(notes.first.text, '');
  });

  test('loads history once and retains latest device APK', () async {
    final client = ReleaseClient(release('1.3.0'), [
      release('1.1.0'),
      release('1.2.0'),
    ]);
    final update = await fetchUpdate('1.0.0', client: client);
    expect(update!.tag, 'v1.3.0');
    expect(update.changes.map((n) => n.tag), ['v1.3.0', 'v1.2.0', 'v1.1.0']);
    expect(update.historyIncomplete, isFalse);
    expect(client.paths, hasLength(2));
    expect(client.closed, isTrue);
  });

  test(
    'history failure cannot block latest download; current app skips history',
    () async {
      final client = ReleaseClient({
        ...release('1.3.0'),
        'body': "## What's new\n- Fixed playback",
      }, null);
      final update = await fetchUpdate('1.0.0', client: client);
      expect(update!.url.path, '/app.apk');
      expect(update.changes.single.text, '- Fixed playback');
      expect(update.historyIncomplete, isTrue);
      expect(client.closed, isTrue);
      final current = ReleaseClient(release('1.0.0'), null);
      expect(await fetchUpdate('1.0.0', client: current), isNull);
      expect(current.paths, hasLength(1));
    },
  );

  testWidgets(
    'one update dialog expands skipped changes and downloads latest',
    (tester) async {
      bool? download;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  download = await showDialog<bool>(
                    context: context,
                    builder: (_) => UpdateAvailableDialog(
                      installed: '1.0.0',
                      update: AppUpdate(
                        'v1.3.0',
                        apkUrl,
                        changes: const [
                          ReleaseChanges('v1.3.0', 'Fixed\n- Latest fixes'),
                          ReleaseChanges('v1.2.0', '- Earlier fixes'),
                        ],
                      ),
                    ),
                  );
                },
                child: const Text('Check'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Check'));
      await tester.pumpAndSettle();
      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('v1.0.0 → v1.3.0'), findsOneWidget);
      expect(find.text('Fixed\n• Latest fixes'), findsOneWidget);
      expect(find.text('• Earlier fixes'), findsNothing);
      await tester.tap(find.text('v1.2.0'));
      await tester.pumpAndSettle();
      expect(find.text('• Earlier fixes'), findsOneWidget);
      await tester.ensureVisible(find.text('Download'));
      await tester.tap(find.text('Download'));
      await tester.pumpAndSettle();
      expect(download, isTrue);
    },
  );

  testWidgets(
    'long update notes scroll on small and landscape screens with large text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      for (final size in [const Size(375, 812), const Size(812, 375)]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(2),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: Scaffold(
              body: UpdateAvailableDialog(
                installed: '1.0.0',
                update: AppUpdate(
                  'v1.3.0',
                  apkUrl,
                  historyIncomplete: true,
                  changes: [
                    ReleaseChanges(
                      'v1.3.0',
                      List.filled(30, '- Playback improvements.').join('\n'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Download'), findsOneWidget);
        expect(find.text('Later'), findsOneWidget);
      }
    },
  );

  testWidgets('download dialog shows compact indeterminate progress', (
    tester,
  ) async {
    final path = Completer<String?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('mv/app'),
      (_) => path.future,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('mv/app'),
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: UpdateDownloadDialog(update: AppUpdate('v1.0.1', apkUrl)),
      ),
    );
    expect(find.text('Downloading update'), findsOneWidget);
    expect(find.text('v1.0.1'), findsOneWidget);
    expect(find.text('0.0 MB'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    final progress = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(progress.value, isNull);
    expect(progress.semanticsLabel, 'Update download');
    await tester.pumpWidget(const SizedBox.shrink());
    path.complete(null);
    await tester.pump();
  });

  test('selects the TV APK only for TV devices', () {
    final data = release('1.0.1');
    (data['assets'] as List).add({
      'name': 'Muan-TV-v1.0.1.apk',
      'browser_download_url': 'https://example.com/tv.apk',
    });
    expect(parseUpdate(data, '1.0.0', isTv: true)?.url.path, '/tv.apk');
    expect(parseUpdate(data, '1.0.0')?.url.path, '/app.apk');
  });

  test('streams APK bytes and reports progress', () async {
    final directory = await Directory.systemTemp.createTemp('update-test');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/update.apk');
    final progress = <int>[];
    await downloadUpdate(
      apkUrl,
      file,
      client: DownloadClient(
        DownloadResponse([
          [1, 2],
          [3, 4],
        ]),
      ),
      onProgress: (received, total) {
        expect(total, 4);
        progress.add(received);
      },
    );
    expect(await file.readAsBytes(), [1, 2, 3, 4]);
    expect(progress, [2, 4]);
  });

  test('failed or truncated downloads leave no APK', () async {
    final directory = await Directory.systemTemp.createTemp('update-test');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/update.apk');
    for (final response in [
      DownloadResponse([
        [1],
      ]),
      DownloadResponse([], statusCode: 404),
    ]) {
      await expectLater(
        downloadUpdate(
          apkUrl,
          file,
          client: DownloadClient(response),
          onProgress: (_, _) {},
        ),
        throwsA(isA<HttpException>()),
      );
      expect(await file.exists(), isFalse);
    }
    await expectLater(
      downloadUpdate(
        Uri.parse('https://example.com/app.apk'),
        file,
        client: DownloadClient(DownloadResponse([])),
        onProgress: (_, _) {},
      ),
      throwsFormatException,
    );
  });

  testWidgets('download failure shows retry and cancel controls', (
    tester,
  ) async {
    // A rejected URL exercises the visible failure and retry controls without network.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('mv/app'),
      (call) async => '/unused/update.apk',
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('mv/app'),
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: UpdateDownloadDialog(
          update: AppUpdate('v1.0.1', Uri.parse('https://example.com/app.apk')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Download failed:'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
  });

  test('compares all numeric version components', () {
    expect(parseUpdate(release('1.10.0'), '1.9.9')?.tag, 'v1.10.0');
    expect(parseUpdate(release('1.0.1'), '1.0.0'), isNotNull);
    expect(parseUpdate(release('1.0.0'), '1.0.0'), isNull);
    expect(parseUpdate(release('1.0.0'), '2.0.0'), isNull);
  });

  test('rejects malformed versions, missing APK and unsafe URLs', () {
    for (final data in [
      <String, dynamic>{},
      {...release('1.0.0'), 'tag_name': 'v1.0-beta'},
      {...release('1.0.0'), 'assets': []},
      {
        'tag_name': 'v1.0.0',
        'assets': [
          {
            'name': 'Muan-v1.0.0.apk',
            'browser_download_url': 'file:///tmp/app.apk',
          },
        ],
      },
    ]) {
      expect(() => parseUpdate(data, '0.1.0'), throwsFormatException);
    }
    expect(
      () => parseUpdate(release('1.0.0'), 'unknown'),
      throwsFormatException,
    );
  });

  test('network failures close the client', () async {
    final client = FailingClient();
    await expectLater(
      fetchUpdate('1.0.0', client: client),
      throwsA(isA<SocketException>()),
    );
    expect(client.closed, isTrue);
  });

  for (final manual in [false, true]) {
    testWidgets('version failure is ${manual ? "reported" : "silent"}', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('mv/app'),
        (_) async => throw PlatformException(code: 'unavailable'),
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('mv/app'),
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => checkForUpdates(context, manual: manual),
                child: const Text('Check'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Check'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Could not check for updates:'),
        manual ? findsOneWidget : findsNothing,
      );
    });
  }
}
