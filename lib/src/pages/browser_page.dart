import 'dart:collection';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/catalog.dart';
import '../core/browsing_data.dart';
import '../theme/theme.dart';
import '../core/ad_blocking.dart';
import '../core/browser_protection.dart';
import '../core/settings.dart';
import '../core/media_playback.dart';
import '../core/tv_remote.dart';
import 'tv_remote_page.dart';
import '../widgets/adguard_controls.dart';
import '../widgets/browser_navigation_buttons.dart';
import '../widgets/adguard_status.dart';

enum BrowserLoadState { loading, loaded, failed }

class BrowserPage extends StatefulWidget {
  const BrowserPage({
    super.key,
    required this.site,
    required this.catalog,
    required this.settings,
    this.initialUrl,
    this.compact = false,
    this.toolbarTitle,
    this.onLoadStateChanged,
    this.loadTimeout,
    this.adGuardEngine,
  });
  final bool compact;
  final Widget? toolbarTitle;
  final Site site;
  final Catalog catalog;
  final SiteSettings settings;
  final Uri? initialUrl;
  final ValueChanged<BrowserLoadState>? onLoadStateChanged;
  final Duration? loadTimeout;
  final AdGuardEngine? adGuardEngine;

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> with RouteAware {
  static const _tapChannel = MethodChannel('mv/tap');
  final _mediaOwner = MediaPlayback.newOwner();
  bool get _supportsMedia =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      !TvRemoteLink.instance.isTv;
  void _mediaChanged() {
    if (mounted) setState(() {});
  }

  InAppWebViewController? _controller;
  late final PullToRefreshController? _pullToRefresh =
      !kIsWeb &&
          !TvRemoteLink.instance.isTv &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)
      ? PullToRefreshController(onRefresh: _refreshPage)
      : null;

  Future<void> _refreshPage() async {
    if (_controller == null || _playingOnTv) {
      await _pullToRefresh?.endRefreshing();
      return;
    }
    setState(() => _error = null);
    try {
      await _controller!.reload();
    } catch (_) {
      await _pullToRefresh?.endRefreshing();
      if (mounted) setState(() => _error = 'โหลดหน้าเว็บใหม่ไม่สำเร็จ');
    }
  }

  bool _isSaved(String collection) {
    final uri = _currentUrl ?? widget.initialUrl ?? widget.site.url;
    return widget.settings.browsing
        .savedPages(collection)
        .any(
          (page) =>
              page.siteId == widget.site.id &&
              page.identityUrl == normalizeIdentityUrl(uri),
        );
  }

  Future<void> _showSaveOptions() async {
    final collection = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in const {
              'favorite': 'รายการโปรด',
              'watchLater': 'ดูภายหลัง',
            }.entries)
              ListTile(
                leading: Icon(
                  entry.key == 'favorite'
                      ? Icons.favorite_border
                      : Icons.watch_later_outlined,
                ),
                title: Text(entry.value),
                subtitle: Text(
                  _isSaved(entry.key)
                      ? 'บันทึกแล้ว · แตะเพื่อนำออก'
                      : 'แตะเพื่อเพิ่ม',
                ),
                trailing: _isSaved(entry.key)
                    ? const Icon(Icons.check)
                    : const Icon(Icons.add),
                onTap: () => Navigator.pop(context, entry.key),
              ),
          ],
        ),
      ),
    );
    if (collection != null && mounted) await _saveCurrentPage(collection);
  }

  UserScript? _script;
  UserScript? _adguardScript;
  int _webRevision = 0;
  int _navigationEpoch = 0;
  Uri? _currentUrl;
  String _settingsSnapshot = '';
  int _preparationGeneration = 0;
  bool _preparationFailed = false;
  bool _bypassAdGuard = false;
  AdGuardEngine get _engine => widget.adGuardEngine ?? AdGuardEngine.instance;
  BrowserProtection get _protection => BrowserProtection(
    catalog: widget.catalog,
    site: widget.site,
    settings: widget.settings,
    engine: _engine,
  );

  Future<void> _reloadProtection() async {
    final url = await _controller?.getUrl();
    if (!mounted || _playingOnTv) return;
    _resumeUrl =
        url?.uriValue ?? _currentUrl ?? widget.initialUrl ?? widget.site.url;
    _navigationEpoch++;
    if (_supportsMedia) await MediaPlayback.instance.detach(_mediaOwner);
    if (!mounted) return;
    setState(() {
      _bypassAdGuard = false;
      _script = null;
      _adguardScript = null;
      _controller = null;
      _webRevision++;
    });
    await _prepareScript();
  }

  Future<void> _showAdGuard() async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('ตัวกรอง · ${widget.site.name}'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: AdGuardControls(
              settings: widget.settings,
              siteId: widget.site.id,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('ปิด'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              _reloadProtection();
            },
            child: const Text('โหลดหน้าใหม่'),
          ),
        ],
      ),
    );
  }

  double _progress = 0;
  String? _error;
  bool _canGoBack = false;
  bool _canGoForward = false;
  Timer? _loadTimeout;
  PageRoute<dynamic>? _route;
  Uri? _resumeUrl;
  bool _playingOnTv = false;
  bool _fullscreen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaPlayback.instance.removeListener(_mediaChanged);
    MediaPlayback.instance.addListener(_mediaChanged);
    final route = ModalRoute.of(context);
    if (route is PageRoute && route != _route) {
      remoteRoutes.unsubscribe(this);
      _route = route;
      remoteRoutes.subscribe(this, route);
    }
  }

  @override
  void didPush() => _active(true);
  @override
  void didPopNext() {
    _active(true);
    if (_settingsSnapshot != _protection.settingsSnapshot) {
      unawaited(_reloadProtection());
    }
  }

  @override
  void didPushNext() => _active(false);
  @override
  void didPop() => _active(false);

  void _attachMedia() {
    if (_supportsMedia) {
      unawaited(
        MediaPlayback.instance.attach(
          _mediaOwner,
          widget.catalog.allowedHosts,
          allowSkip: const {
            'youtube',
            'youtube-music',
            'spotify',
          }.contains(widget.site.id),
        ),
      );
    }
  }

  void _active(bool active) {
    if (!active && _supportsMedia) {
      unawaited(MediaPlayback.instance.detach(_mediaOwner));
    }
    if (active && _controller != null) _attachMedia();
    unawaited(TvRemoteLink.instance.browser(active));
  }

  void _loadState(BrowserLoadState state) {
    if (TvRemoteLink.instance.isTv) {
      TvRemoteLink.instance.loadState = state.name;
    }
    widget.onLoadStateChanged?.call(state);
  }

  Future<void> _sendToTv() async {
    final link = TvRemoteLink.instance;
    if (!link.connected) {
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const TvRemotePage()));
    }
    if (!mounted || !link.connected) return;
    final url = await _controller?.getUrl();
    if (url == null) return;
    try {
      validateRemoteCommand({
        'action': 'open',
        'url': url.toString(),
      }, widget.catalog);
      await link.send({'action': 'open', 'url': url.toString()});
      if (mounted) {
        if (_supportsMedia) await MediaPlayback.instance.detach(_mediaOwner);
        if (!mounted) return;
        // Disposing the source WebView stops media even inside cross-origin frames.
        setState(() {
          _resumeUrl = url.uriValue;
          _playingOnTv = true;
          _controller = null;
          _progress = 1;
        });
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const TvRemotePage()));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(remoteError(e))));
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _prepareScript();
  }

  Future<void> _prepareScript({bool retry = false, bool bypass = false}) async {
    final generation = ++_preparationGeneration;
    _bypassAdGuard = bypass;
    _settingsSnapshot = _protection.settingsSnapshot;
    setState(() => _preparationFailed = false);
    try {
      if (retry && widget.settings.blockAdsEnabled) await _engine.retry();
      if (!mounted || generation != _preparationGeneration) return;
      final scripts = await _protection.prepareScripts(
        _resumeUrl ?? widget.initialUrl ?? widget.site.url,
        useAdGuard: !bypass,
      );
      if (_supportsMedia) {
        final media = await rootBundle.loadString(
          'assets/runtime/media_runtime.js',
        );
        scripts.rules.source = '$media;\n${scripts.rules.source}';
      }
      if (!mounted || generation != _preparationGeneration) return;
      setState(() {
        _adguardScript = scripts.adguard;
        _script = scripts.rules;
      });
    } catch (_) {
      if (mounted && generation == _preparationGeneration) {
        setState(() => _preparationFailed = true);
        _loadState(BrowserLoadState.failed);
      }
    }
  }

  @override
  void dispose() {
    remoteRoutes.unsubscribe(this);
    MediaPlayback.instance.removeListener(_mediaChanged);
    if (_supportsMedia) unawaited(MediaPlayback.instance.detach(_mediaOwner));
    _loadTimeout?.cancel();
    super.dispose();
  }

  Future<void> _goBack() async {
    final controller = _controller;
    if (controller != null && await controller.canGoBack()) {
      await controller.goBack();
    } else if (mounted) {
      _preparationGeneration++;
      Navigator.of(context).pop();
    }
  }

  Future<void> _refreshNavState() async {
    final c = _controller;
    if (c == null) return;
    final back = await c.canGoBack();
    final fwd = await c.canGoForward();
    if (!mounted) return;
    setState(() {
      _canGoBack = back;
      _canGoForward = fwd;
    });
  }

  Future<void> _openExternal(Uri uri) async {
    const allowed = {'http', 'https', 'mailto', 'tel'};
    if (!allowed.contains(uri.scheme)) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No app available to open this link')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final script = _script;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _goBack();
      },
      child: Scaffold(
        bottomNavigationBar: MediaPlayback.instance.value || _fullscreen
            ? null
            : TvRemoteLink.instance.isTv
            ? SafeArea(
                child: Row(
                  children: [
                    const SizedBox(width: 16),
                    const Expanded(
                      child: Text(
                        'ลูกศรขยับ · OK คลิก · Menu สลับเคอร์เซอร์',
                        style: TextStyle(fontSize: 14),
                      ),
                    ),
                    IconButton(
                      tooltip: 'เลื่อนหน้าขึ้น',
                      onPressed: () =>
                          TvRemoteLink.instance.input({'action': 'scrollUp'}),
                      icon: const Icon(Icons.vertical_align_top),
                    ),
                    IconButton(
                      tooltip: 'เลื่อนหน้าลง',
                      onPressed: () =>
                          TvRemoteLink.instance.input({'action': 'scrollDown'}),
                      icon: const Icon(Icons.vertical_align_bottom),
                    ),
                  ],
                ),
              )
            : SafeArea(
                top: false,
                child: SizedBox(
                  height: 48,
                  child: Row(
                    children: [
                      Expanded(
                        child: TextButton.icon(
                          onPressed: _canGoBack
                              ? () => _controller?.goBack()
                              : null,
                          icon: const Icon(Icons.arrow_back, size: 20),
                          label: const Text('ย้อนกลับ'),
                        ),
                      ),
                      Expanded(
                        child: TextButton.icon(
                          onPressed: _canGoForward
                              ? () => _controller?.goForward()
                              : null,
                          icon: const Icon(Icons.arrow_forward, size: 20),
                          label: const Text('เดินหน้า'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        appBar: MediaPlayback.instance.value
            ? null
            : AppBar(
                primary: !widget.compact,
                automaticallyImplyLeading: false,
                leadingWidth: widget.compact
                    ? null
                    : BrowserNavigationButtons.width,
                leading: widget.compact
                    ? null
                    : BrowserNavigationButtons(
                        onBack: _goBack,
                        onHome: () {
                          _preparationGeneration++;
                          Navigator.of(context)
                              .popUntil((route) => route.isFirst);
                        },
                      ),
                toolbarHeight: widget.compact ? 48 : kToolbarHeight,
                titleSpacing: widget.toolbarTitle == null ? null : 0,
                title:
                    widget.toolbarTitle ??
                    Text(
                      widget.site.name,
                      style: widget.compact
                          ? const TextStyle(fontSize: 13)
                          : null,
                    ),
                actions: [
                  IconButton(
                    tooltip: 'บันทึกหน้านี้',
                    icon: Icon(
                      _isSaved('favorite') || _isSaved('watchLater')
                          ? Icons.bookmark
                          : Icons.bookmark_border,
                      color: _isSaved('favorite') || _isSaved('watchLater')
                          ? Palette.iconBackground
                          : null,
                    ),
                    onPressed: _showSaveOptions,
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'เครื่องมือเว็บ',
                    icon: const Icon(Icons.more_horiz),
                    onSelected: (value) {
                      if (value == 'refresh') {
                        _refreshPage();
                      } else if (value == 'home') {
                        _preparationGeneration++;
                        Navigator.of(context)
                            .popUntil((route) => route.isFirst);
                      } else if (value == 'back') {
                        _controller?.goBack();
                      } else if (value == 'forward') {
                        _controller?.goForward();
                      } else if (value == 'tv') {
                        if (_playingOnTv) {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const TvRemotePage(),
                            ),
                          );
                        } else {
                          _sendToTv();
                        }
                      } else if (value == 'external') {
                        final uri =
                            _currentUrl ?? widget.initialUrl ?? widget.site.url;
                        _openExternal(uri);
                      } else if (value == 'cursor') {
                        TvRemoteLink.instance.input({'action': 'cursor'});
                      } else if (value == 'adguard') {
                        _showAdGuard();
                      } else {
                        _saveCurrentPage(value);
                      }
                    },
                    itemBuilder: (_) => [
                      ...[
                        const PopupMenuItem(
                          value: 'refresh',
                          child: Text('รีเฟรช'),
                        ),
                        PopupMenuItem(
                          value: 'back',
                          enabled: _canGoBack,
                          child: const Text('ย้อนกลับในเว็บ'),
                        ),
                        PopupMenuItem(
                          value: 'forward',
                          enabled: _canGoForward,
                          child: const Text('เดินหน้า'),
                        ),
                        PopupMenuItem(
                          value: TvRemoteLink.instance.isTv ? 'cursor' : 'tv',
                          child: Text(
                            TvRemoteLink.instance.isTv
                                ? 'สลับเคอร์เซอร์'
                                : _playingOnTv
                                ? 'ควบคุม TV'
                                : 'เปิดบน TV',
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'external',
                          child: Text('เปิดในเบราว์เซอร์ภายนอก'),
                        ),
                      ],
                      PopupMenuItem(
                        value: 'adguard',
                        child: Text('AdGuard และกฎเฉพาะเว็บ'),
                      ),
                      if (!widget.compact)
                        const PopupMenuItem(
                          value: 'home',
                          child: Text('กลับหน้าหลัก'),
                        ),
                    ],
                  ),
                ],
                bottom: _progress < 1
                    ? PreferredSize(
                        preferredSize: const Size.fromHeight(3),
                        child: LinearProgressIndicator(value: _progress),
                      )
                    : null,
              ),
        body: _playingOnTv
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.tv, size: 64),
                    const SizedBox(height: 16),
                    const Text('เปิดบน TV แล้ว หยุดเล่นบนมือถือแล้ว'),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const TvRemotePage()),
                      ),
                      icon: const Icon(Icons.settings_remote),
                      label: const Text('ควบคุม TV'),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _playingOnTv = false;
                        _progress = 0;
                        _error = null;
                      }),
                      child: const Text('เปิดหน้านี้บนมือถืออีกครั้ง'),
                    ),
                  ],
                ),
              )
            : script == null
            ? BrowserPreparation(
                siteName: widget.site.name,
                failed: _preparationFailed,
                onCancel: () {
                  _preparationGeneration++;
                  Navigator.of(context).pop();
                },
                onRetry: () => _prepareScript(retry: true),
                onContinue: () => _prepareScript(bypass: true),
              )
            : Stack(
                children: [
                  InAppWebView(
                    pullToRefreshController: _pullToRefresh,
                    key: ValueKey(_webRevision),
                    initialUrlRequest: URLRequest(
                      url: WebUri.uri(
                        (_resumeUrl ?? widget.initialUrl) != null &&
                                decideNavigation(
                                      (_resumeUrl ?? widget.initialUrl)!,
                                      widget.catalog,
                                      siteId: widget.site.id,
                                    ) ==
                                    NavDecision.allowInApp
                            ? (_resumeUrl ?? widget.initialUrl)!
                            : widget.site.url,
                      ),
                    ),
                    initialUserScripts: UnmodifiableListView([
                      ?_adguardScript,
                      script,
                    ]),
                    initialSettings: InAppWebViewSettings(
                      useHybridComposition: true,
                      useShouldInterceptRequest: true,
                      useOnRenderProcessGone: true,
                      javaScriptEnabled: true,
                      mediaPlaybackRequiresUserGesture: false,
                      allowsInlineMediaPlayback: true,
                      allowBackgroundAudioPlaying: _supportsMedia,
                      mixedContentMode:
                          MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                      supportMultipleWindows: false,
                      javaScriptCanOpenWindowsAutomatically: false,
                    ),
                    onWebViewCreated: (c) {
                      _controller = c;
                      _attachMedia();
                      c.addJavaScriptHandler(
                        handlerName: 'mvAdguardRules',
                        callback: (args) async {
                          if (_bypassAdGuard ||
                              !widget.settings.blockAdsEnabled ||
                              args.isEmpty ||
                              args[0] is! String) {
                            return null;
                          }
                          final epoch = _navigationEpoch;
                          final rules = await _protection.pageRules(
                            args[0] as String,
                            args.length > 1 && args[1] is String
                                ? args[1] as String
                                : null,
                          );
                          return mounted && epoch == _navigationEpoch
                              ? rules
                              : null;
                        },
                      );
                      c.addJavaScriptHandler(
                        handlerName: 'mvTap',
                        callback: (args) => _nativeTap(args),
                      );
                    },
                    shouldInterceptRequest: (_, request) {
                      if (_bypassAdGuard) return Future.value(null);
                      final epoch = _navigationEpoch;
                      return _protection.interceptRequest(
                        request,
                        _currentUrl,
                        isCurrent: () => mounted && epoch == _navigationEpoch,
                      );
                    },
                    onRenderProcessGone: (_, _) {
                      _controller = null;
                      if (mounted) {
                        setState(
                          () => _error = 'หน้าเว็บหยุดทำงาน · โหลดหน้าใหม่เพื่อลองอีกครั้ง',
                        );
                      }
                    },
                    onReceivedIcon: (_, icon) =>
                        widget.settings.saveFavicon(widget.site.id, icon),
                    shouldOverrideUrlLoading: (c, action) async {
                      final uri = action.request.url?.uriValue;
                      if (uri == null) return NavigationActionPolicy.CANCEL;
                      final decision = decideNavigation(
                        uri,
                        widget.catalog,
                        siteId: widget.site.id,
                      );
                      if (kDebugMode) {
                        debugPrint(
                          '[navigation] ${decision.name} '
                          '${uri.scheme}://${uri.host}${uri.path} '
                          'mainFrame=${action.isForMainFrame}',
                        );
                      }
                      if (decision == NavDecision.allowInApp) {
                        return NavigationActionPolicy.ALLOW;
                      }
                      await _openExternal(uri);
                      return NavigationActionPolicy.CANCEL;
                    },
                    onLoadStart: (c, url) {
                      if (kDebugMode && url != null) {
                        final uri = url.uriValue;
                        debugPrint(
                          '[navigation] loadStart '
                          '${uri.scheme}://${uri.host}${uri.path}',
                        );
                      }
                      _navigationEpoch++;
                      _currentUrl = url?.uriValue;
                      _loadTimeout?.cancel();
                      final timeout = widget.loadTimeout;
                      if (timeout != null) {
                        _loadTimeout = Timer(timeout, () {
                          if (!mounted) return;
                          _pullToRefresh?.endRefreshing();
                          setState(() => _error = 'Timed out');
                          _loadState(BrowserLoadState.failed);
                          _controller?.stopLoading();
                        });
                      }
                      setState(() => _error = null);
                      _loadState(BrowserLoadState.loading);
                    },
                    onProgressChanged: (c, p) {
                      if (p == 100) _pullToRefresh?.endRefreshing();
                      setState(() => _progress = p / 100);
                    },
                    onLoadStop: (c, url) async {
                      _pullToRefresh?.endRefreshing();
                      _loadTimeout?.cancel();
                      // Rules are idempotent, so reapplying after navigation is safe.
                      await c.evaluateJavascript(source: script.source);
                      await _refreshNavState();
                      final uri = url?.uriValue;
                      _loadState(
                        _error == null
                            ? BrowserLoadState.loaded
                            : BrowserLoadState.failed,
                      );
                      if (uri != null &&
                          decideNavigation(
                                uri,
                                widget.catalog,
                                siteId: widget.site.id,
                              ) ==
                              NavDecision.allowInApp &&
                          _error == null) {
                        await widget.settings.browsing.recordVisit(
                          widget.site,
                          uri,
                          await c.getTitle(),
                        );
                      }
                    },
                    onUpdateVisitedHistory: (c, url, _) async {
                      _currentUrl = url?.uriValue ?? _currentUrl;
                      await _refreshNavState();
                    },
                    onReceivedError: (c, request, error) {
                      if (request.isForMainFrame ?? false) {
                        _loadTimeout?.cancel();
                        _pullToRefresh?.endRefreshing();
                        setState(() => _error = error.description);
                        _loadState(BrowserLoadState.failed);
                      }
                    },
                    onReceivedHttpError: (c, request, response) {
                      if ((request.isForMainFrame ?? false) &&
                          (response.statusCode ?? 0) >= 400) {
                        _loadTimeout?.cancel();
                        _pullToRefresh?.endRefreshing();
                        setState(() => _error = 'HTTP ${response.statusCode}');
                        _loadState(BrowserLoadState.failed);
                      }
                    },
                    // Default behavior cancels on TLS errors; never proceed.
                    onReceivedServerTrustAuthRequest: (c, challenge) async =>
                        ServerTrustAuthResponse(
                          action: ServerTrustAuthResponseAction.CANCEL,
                        ),
                    onEnterFullscreen: (c) => _setFullscreen(true),
                    onExitFullscreen: (c) => _setFullscreen(false),
                    onPermissionRequest: (c, request) async =>
                        _protection.permissionResponse(request),
                  ),
                  if (widget.settings.blockAdsEnabled && _adguardScript == null)
                    const Align(
                      alignment: Alignment.topCenter,
                      child: Material(
                        child: Padding(
                          padding: EdgeInsets.all(12),
                          child: Text(
                            'ไม่มี AdGuard สำหรับหน้านี้ · กฎเฉพาะเว็บยังทำงาน',
                          ),
                        ),
                      ),
                    ),
                  if (_error != null)
                    _ErrorView(
                      message: _error!,
                      onRetry: () {
                        setState(() => _error = null);
                        if (_controller == null) {
                          _reloadProtection();
                        } else {
                          _controller?.reload();
                        }
                      },
                    ),
                ],
              ),
      ),
    );
  }

  Future<void> _saveCurrentPage(String collection) async {
    final url = await _controller?.getUrl();
    if (url == null ||
        decideNavigation(
              url.uriValue,
              widget.catalog,
              siteId: widget.site.id,
            ) !=
            NavDecision.allowInApp) {
      return;
    }
    final title = await _controller?.getTitle() ?? '';
    Object? rawPoster;
    try {
      rawPoster = await _controller?.evaluateJavascript(
        source: """document.querySelector('meta[property="og:image"]')?.content || document.querySelector('meta[name="twitter:image"]')?.content || ''""",
      );
    } catch (_) {}
    final poster = rawPoster is String && rawPoster.trim().isNotEmpty
        ? url.uriValue.resolve(rawPoster.trim())
        : null;
    await widget.settings.browsing.toggleSavedPage(
      widget.site,
      url.uriValue,
      title,
      collection,
      posterUrl:
          poster != null &&
              (poster.scheme == 'https' || poster.scheme == 'http')
          ? poster.toString()
          : null,
    );
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('รายการบันทึกอัปเดตแล้ว')));
    }
  }

  // Only taps requested by an allowlisted page are forwarded to native input.
  Future<bool> _nativeTap(List<dynamic> args) async {
    if (args.length != 3 || args.any((a) => a is! num || !a.isFinite)) {
      return false;
    }
    final url = await _controller?.getUrl();
    final host = url?.host ?? '';
    if (!widget.catalog.isAllowedHost(host)) return false;
    return await _tapChannel.invokeMethod<bool>('tap', {
          'x': (args[0] as num).toDouble(),
          'y': (args[1] as num).toDouble(),
          'viewportWidth': (args[2] as num).toDouble(),
        }) ==
        true;
  }

  Future<void> _setFullscreen(bool on) async {
    if (mounted) setState(() => _fullscreen = on);
    if (TvRemoteLink.instance.isTv) {
      await TvRemoteLink.channel.invokeMethod('fullscreen', {'active': on});
    }
    await SystemChrome.setEnabledSystemUIMode(
      on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    await SystemChrome.setPreferredOrientations(
      on
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : TvRemoteLink.instance.isTv
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : DeviceOrientation.values,
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: 12),
            Text(
              'Could not load page',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
