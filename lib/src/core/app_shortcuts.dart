import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:quick_actions/quick_actions.dart';

import 'catalog.dart';
import 'tv_remote.dart';
import 'website_usage.dart';

bool get supportsAppShortcuts =>
    !kIsWeb &&
    defaultTargetPlatform == TargetPlatform.android &&
    !TvRemoteLink.instance.isTv;

class AppShortcuts with WidgetsBindingObserver {
  AppShortcuts({
    required this.catalog,
    required this.usage,
    required this.onAction,
    required this.enabled,
    this.quickActions = const QuickActions(),
  });

  final Catalog catalog;
  final WebsiteUsage usage;
  final ValueChanged<String> onAction;
  final bool enabled;
  final QuickActions quickActions;
  Future<void> _pending = Future.value();
  String? _published;
  bool _disposed = false;

  Future<void> initialize() async {
    if (!enabled || _disposed) return;
    WidgetsBinding.instance.addObserver(this);
    usage.addListener(_usageChanged);
    try {
      await quickActions.initialize((action) {
        if (!_disposed) onAction(action);
      });
    } catch (error) {
      debugPrint('Shortcut initialization failed: $error');
    }
    await refresh();
  }

  void _usageChanged() => unawaited(refresh());

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  Future<void> refresh() {
    if (!enabled || _disposed) return Future.value();
    return _pending = _pending.then((_) async {
      if (_disposed) return;
      try {
        final sites = await usage.rankedSites(catalog);
        if (_disposed) return;
        final items = [
          for (final site in sites)
            ShortcutItem(
              type: 'website:${site.id}',
              localizedTitle: site.name,
              icon: _icons[site.id] ?? 'shortcut_web',
            ),
          const ShortcutItem(
            type: 'action:favorites',
            localizedTitle: 'รายการโปรด',
            icon: 'shortcut_favorites',
          ),
        ];
        final signature = jsonEncode([
          for (final item in items) [item.type, item.localizedTitle, item.icon],
        ]);
        if (signature == _published) return;
        await quickActions.setShortcutItems(items);
        _published = signature;
      } catch (error) {
        debugPrint('Shortcut update failed: $error');
      }
    });
  }

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    usage.removeListener(_usageChanged);
  }

  // shortcut: new catalog sites use the generic icon until a bundled mark is added.
  static const _icons = {
    'serieday': 'shortcut_serieday',
    '037hdd': 'shortcut_037hdd',
    'goseries4k': 'shortcut_goseries4k',
    'movie2freehd': 'shortcut_movie2freehd',
    'animeruka': 'shortcut_animeruka',
    'youtube': 'shortcut_youtube',
    'youtube-music': 'shortcut_youtube_music',
    'spotify': 'shortcut_spotify',
    'google': 'shortcut_web',
  };
}
