import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muan/src/core/shared_links.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('extracts shared URLs and preserves YouTube video and timestamp', () {
    expect(
      sharedLink('ดูคลิปนี้\nhttps://youtu.be/abc_123?t=42&si=xyz')!.toString(),
      'https://www.youtube.com/watch?t=42&si=xyz&v=abc_123',
    );
    expect(
      sharedLink('https://www.youtube.com/shorts/abc?feature=share')!.path,
      '/shorts/abc',
    );
    expect(
      sharedLink('บทความ https://example.org/read?q=แมว.')!.host,
      'example.org',
    );
    expect(
      sharedLink('https://music.youtube.com/watch?v=abc')!.host,
      'music.youtube.com',
    );
    for (final text in [
      'hello',
      'intent://video',
      'javascript:alert(1)',
      'https://user@example.org',
      'https://example.org:444',
      'https://youtu.be/',
      'https://youtu.be/a/b',
      'https://',
    ]) {
      expect(sharedLink(text), isNull, reason: text);
    }
    expect(
      sharedLink('http://example.org/article?q=1')!.toString(),
      'https://example.org/article?q=1',
    );
    expect(sharedLink('x' * 32769), isNull);
  });

  test(
    'drains startup and running shares once and stops after disposal',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final queue = Queue<String>.of(['https://youtu.be/first']);
      final received = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SharedLinks.channel, (call) async {
        expect(call.method, 'take');
        return queue.isEmpty ? null : queue.removeFirst();
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SharedLinks.channel, null),
      );
      final links = SharedLinks(onText: (text) async => received.add(text));
      await links.initialize();
      expect(received, ['https://youtu.be/first']);
      queue.add('https://youtu.be/second');
      Future<void> notify() async {
        await messenger.handlePlatformMessage(
          'mv/share',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('available'),
          ),
          (_) {},
        );
        await Future<void>.delayed(Duration.zero);
      }

      await notify();
      await notify();
      expect(received, ['https://youtu.be/first', 'https://youtu.be/second']);
      links.dispose();
      queue.add('https://youtu.be/third');
      await notify();
      expect(received.length, 2);
    },
  );
}
