import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Extract a web link from shared text or an Open with URL; prefer HTTPS.
Uri? sharedLink(String text) {
  if (text.length > 32768) return null;
  for (final match in RegExp(
    r'''https?://[^\s<>"\u0000-\u001f]+''',
    caseSensitive: false,
  ).allMatches(text)) {
    final raw = match.group(0)!.replaceFirst(RegExp(r'[.,!;\u3002]+$'), '');
    var uri = Uri.tryParse(raw);
    if (raw.length > 8192 ||
        uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.port != (uri.scheme == 'http' ? 80 : 443)) {
      continue;
    }
    // HTTP entry links are upgraded because the app requires encrypted traffic.
    if (uri.scheme == 'http') uri = uri.replace(scheme: 'https', port: 443);
    if (uri.host == 'youtu.be' || uri.host == 'www.youtu.be') {
      if (uri.pathSegments.length != 1 || uri.pathSegments.first.isEmpty) {
        continue;
      }
      return Uri.https('www.youtube.com', '/watch', {
        ...uri.queryParameters,
        'v': uri.pathSegments.first,
      });
    }
    return uri;
  }
  return null;
}

class SharedLinks {
  SharedLinks({required this.onText});
  static const channel = MethodChannel('mv/share');
  final Future<void> Function(String) onText;
  Future<void> _pending = Future.value();
  bool _disposed = false;

  Future<void> initialize() async {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        _disposed) {
      return;
    }
    channel.setMethodCallHandler((call) async {
      if (call.method == 'available') unawaited(_drain());
    });
    await _drain();
  }

  Future<void> _drain() => _pending = _pending
      .then((_) async {
        while (!_disposed) {
          final text = await channel.invokeMethod<String>('take');
          if (text == null || _disposed) break;
          await onText(text);
        }
      })
      .catchError((Object error) {
        debugPrint('Shared link could not be opened: $error');
      });

  void dispose() {
    _disposed = true;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      channel.setMethodCallHandler(null);
    }
  }
}
