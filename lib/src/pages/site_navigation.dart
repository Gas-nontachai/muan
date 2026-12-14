import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_shortcuts.dart';
import '../core/catalog.dart';
import '../core/settings.dart';
import 'browser_page.dart';

void recordSiteOpen(Site site, SiteSettings settings) {
  if (!supportsAppShortcuts) return;
  unawaited(
    settings.websiteUsage.recordVisit(site).catchError((Object error) {
      debugPrint('Shortcut usage could not be saved: $error');
    }),
  );
}

MaterialPageRoute<void> siteRoute({
  required Site site,
  required Catalog catalog,
  required SiteSettings settings,
  Uri? initialUrl,
}) => MaterialPageRoute<void>(
  settings: RouteSettings(name: 'website:${site.id}'),
  builder: (_) => BrowserPage(
    site: site,
    catalog: catalog,
    settings: settings,
    initialUrl: initialUrl,
  ),
);

void openSite(
  BuildContext context, {
  required Site site,
  required Catalog catalog,
  required SiteSettings settings,
  Uri? initialUrl,
  bool countVisit = false,
}) {
  if (countVisit) recordSiteOpen(site, settings);
  Navigator.of(context).push(
    siteRoute(
      site: site,
      catalog: catalog,
      settings: settings,
      initialUrl: initialUrl,
    ),
  );
}

class ShortcutNavigator extends NavigatorObserver {
  ShortcutNavigator({
    required this.catalog,
    required this.settings,
    required this.showFavorites,
  });
  final Catalog catalog;
  final SiteSettings settings;
  final _ready = Completer<void>();
  final _routes = <Route<dynamic>>[];
  final VoidCallback showFavorites;
  Future<void> _pending = Future.value();
  bool _disposed = false;

  void ready() {
    if (!_ready.isCompleted) _ready.complete();
  }

  void dispose() {
    _disposed = true;
    ready();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.add(route);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute == null) {
        _routes.removeAt(index);
      } else {
        _routes[index] = newRoute;
      }
    }
  }

  Future<void> handle(String action) => _pending = _pending
      .then((_) async {
        await _ready.future;
        if (_disposed) return;
        final nav = navigator;
        if (nav == null) return;
        final favorites = action == 'action:favorites';
        final site = action.startsWith('website:')
            ? catalog.sites
                  .where((s) => s.enabled && 'website:${s.id}' == action)
                  .firstOrNull
            : null;
        if (site == null && !favorites) {
          nav.popUntil((route) => route.isFirst);
          return;
        }
        if (favorites) {
          nav.popUntil((route) => route.isFirst);
          showFavorites();
          await WidgetsBinding.instance.endOfFrame;
          return;
        }
        recordSiteOpen(site!, settings);
        final existing = _routes
            .where((route) => route.settings.name == action)
            .lastOrNull;
        if (existing != null) {
          nav.popUntil((route) => route == existing);
        } else {
          nav.popUntil((route) => route.isFirst);
          nav.push(siteRoute(site: site, catalog: catalog, settings: settings));
        }
        await WidgetsBinding.instance.endOfFrame;
      })
      .catchError((Object error) {
        debugPrint('Shortcut navigation failed: $error');
      });
}
