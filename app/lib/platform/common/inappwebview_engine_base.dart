import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/contracts/browser_engine.dart';
import '../../core/contracts/external_launcher.dart';
import '../../core/error/error_taxonomy.dart';
import '../../core/scripts/scroll_capture_script.dart';
import '../../core/theme/theme_builder.dart';
import '../../core/utils/url_utils.dart';

/// The error a failed page load becomes.
AppError errorForLoad(WebResourceError error) {
  if (error.type == WebResourceErrorType.NOT_CONNECTED_TO_INTERNET) {
    return const NetworkError.offline();
  }
  if (error.type == WebResourceErrorType.TIMEOUT) {
    return const NetworkError.timeout();
  }
  return WebViewError.loadFailed(detail: error.description);
}

/// True when the load stopped because another one started or the person
/// pressed stop. That is not an error to show.
bool isCancelledLoad(WebResourceError error) =>
    error.type == WebResourceErrorType.CANCELLED;

/// What the web view should do for each policy decision.
NavigationActionPolicy policyFor(NavigationDecision decision) {
  return decision is AllowNavigation
      ? NavigationActionPolicy.ALLOW
      : NavigationActionPolicy.CANCEL;
}

/// The contract request for a plugin navigation action.
NavigationRequest requestFor(String tabId, NavigationAction action) {
  return NavigationRequest(
    tabId: tabId,
    uri: action.request.url ?? Uri(),
    isMainFrame: action.isForMainFrame,
    hasGesture: action.hasGesture ?? false,
  );
}

List<T> _enumsOf<T>(Object? names, T? Function(String) parse) => <T>[
  for (final Object? name in (names as List<Object?>? ?? const <Object?>[]))
    ?parse(name! as String),
];

/// The plugin's content blocker for one rule in WebKit's shape.
///
/// Built directly: the plugin's own `fromMap` passes a missing
/// `url-filter-is-case-sensitive` into a non-null `bool`, which throws.
/// A rule with an action the plugin does not know is skipped (null).
@visibleForTesting
ContentBlocker? contentBlockerFor(Map<String, Object?> entry) {
  final Map<String, Object?> trigger =
      (entry['trigger']! as Map<String, Object?>);
  final Map<String, Object?> action =
      (entry['action']! as Map<String, Object?>);
  final ContentBlockerActionType? type =
      ContentBlockerActionType.fromNativeValue(action['type'] as String?);
  if (type == null) {
    return null;
  }
  // A resource type the plugin does not know is dropped by it, which would
  // widen the rule to every type. Such a rule is skipped instead.
  final int namedTypes =
      (trigger['resource-type'] as List<Object?>?)?.length ?? 0;
  final List<ContentBlockerTriggerResourceType> knownTypes =
      _enumsOf<ContentBlockerTriggerResourceType>(
        trigger['resource-type'],
        ContentBlockerTriggerResourceType.fromNativeValue,
      );
  final int namedLoads = (trigger['load-type'] as List<Object?>?)?.length ?? 0;
  final List<ContentBlockerTriggerLoadType> knownLoads =
      _enumsOf<ContentBlockerTriggerLoadType>(
        trigger['load-type'],
        ContentBlockerTriggerLoadType.fromNativeValue,
      );
  if (knownTypes.length != namedTypes || knownLoads.length != namedLoads) {
    return null;
  }
  List<String> strings(String key) => <String>[
    ...(trigger[key] as List<Object?>? ?? const <Object?>[]).cast<String>(),
  ];
  return ContentBlocker(
    trigger: ContentBlockerTrigger(
      urlFilter: trigger['url-filter']! as String,
      resourceType: knownTypes,
      loadType: knownLoads,
      ifDomain: strings('if-domain'),
      unlessDomain: strings('unless-domain'),
      ifTopUrl: strings('if-top-url'),
      unlessTopUrl: strings('unless-top-url'),
    ),
    action: ContentBlockerAction(
      type: type,
      selector: action['selector'] as String?,
    ),
  );
}

/// [BrowserEngine] over `flutter_inappwebview`, shared by both platforms.
/// The platform engines only adjust settings.
abstract class InAppWebViewEngineBase implements BrowserEngine {
  InAppWebViewEngineBase({
    required this.launcher,
    bool safeBrowsingEnabled = true,
  }) : _safeBrowsing = safeBrowsingEnabled;

  /// Opens addresses the policy sends to other apps.
  @protected
  final ExternalLauncher launcher;
  final bool _safeBrowsing;
  final Map<String, InAppWebViewController> _controllers =
      <String, InAppWebViewController>{};
  NavigationPolicy? _policy;
  List<ContentBlocker> _blockers = const <ContentBlocker>[];
  PageScriptProvider? _pageScripts;

  /// Whether network blocking rules are handed to the plugin. iPhone turns
  /// this off until WebKit's acceptance of the lists has been proven: the
  /// plugin compiles one list per view and, if WebKit refuses it, never loads
  /// the page.
  @protected
  bool get applyContentRules => true;

  @override
  bool get appliesContentRules => applyContentRules;

  /// Platform-specific changes to the settings of a tab.
  @protected
  void configureSettings(InAppWebViewSettings settings, TabViewConfig config) {}

  /// The user agent of a tab, or null for the web view's own.
  @protected
  String? userAgentFor(TabViewConfig config) => null;

  /// The settings a tab is created with.
  ///
  /// `incognito` is never set: on Android it clears the cookies of every web
  /// view, so private tabs are handled by host-scoped cleanup instead.
  @visibleForTesting
  InAppWebViewSettings settingsFor(TabViewConfig config) {
    final InAppWebViewSettings settings = InAppWebViewSettings(
      javaScriptEnabled: true,
      supportMultipleWindows: true,
      javaScriptCanOpenWindowsAutomatically: false,
      allowsInlineMediaPlayback: true,
      mediaPlaybackRequiresUserGesture: true,
      useHybridComposition: true,
      useShouldOverrideUrlLoading: true,
      safeBrowsingEnabled: _safeBrowsing,
      isFraudulentWebsiteWarningEnabled: _safeBrowsing,
      transparentBackground: false,
      supportZoom: true,
      builtInZoomControls: false,
      displayZoomControls: false,
      allowFileAccess: false,
      userAgent: userAgentFor(config),
      isInspectable: kDebugMode,
    );
    if (applyContentRules && _blockers.isNotEmpty) {
      settings.contentBlockers = _blockers;
    }
    configureSettings(settings, config);
    return settings;
  }

  @override
  void setNavigationPolicy(NavigationPolicy policy) => _policy = policy;

  /// Decides a navigation. A policy that throws never blocks browsing.
  @visibleForTesting
  Future<NavigationActionPolicy> decide(
    String tabId,
    NavigationAction action,
  ) async {
    final NavigationPolicy? policy = _policy;
    if (policy == null) {
      return NavigationActionPolicy.ALLOW;
    }
    final NavigationRequest request = requestFor(tabId, action);
    final NavigationDecision decision;
    try {
      decision = policy(request);
    } on Exception {
      return NavigationActionPolicy.ALLOW;
    }
    switch (decision) {
      case AllowNavigation():
      case BlockNavigation():
        break;
      case OpenExternally(:final Uri uri):
        unawaited(_openExternally(tabId, uri));
      case RedirectNavigation(:final Uri uri):
        final InAppWebViewController? controller = _controllers[tabId];
        if (controller != null) {
          unawaited(
            controller.loadUrl(urlRequest: URLRequest(url: WebUri.uri(uri))),
          );
        }
    }
    return policyFor(decision);
  }

  Future<void> _openExternally(String tabId, Uri uri) async {
    final bool opened = await launcher.openExternalApp(uri);
    if (opened || uri.scheme != 'intent') {
      return;
    }
    // No app could handle the link: use the page it names, if any.
    final Uri? fallback = parseIntentUri(uri.toString())?.fallbackUrl;
    final InAppWebViewController? controller = _controllers[tabId];
    if (fallback != null && controller != null) {
      await controller.loadUrl(
        urlRequest: URLRequest(url: WebUri.uri(fallback)),
      );
    }
  }

  @override
  void setPageScripts(PageScriptProvider? provider) => _pageScripts = provider;

  @override
  Future<void> setContentRules(ContentRules rules) async {
    if (!applyContentRules) {
      return;
    }
    _blockers = <ContentBlocker>[
      for (final Map<String, Object?> entry in rules.entries)
        ?contentBlockerFor(entry),
    ];
    for (final InAppWebViewController controller in <InAppWebViewController>[
      ..._controllers.values,
    ]) {
      try {
        final InAppWebViewSettings? current = await controller.getSettings();
        if (current == null) {
          continue;
        }
        current.contentBlockers = _blockers;
        await controller.setSettings(settings: current);
      } on Exception {
        // A view that went away while we asked keeps nothing to update.
      }
    }
  }

  /// Runs the page script for [url] in [controller], if there is one.
  Future<void> _runPageScript(
    InAppWebViewController controller,
    WebUri? url,
  ) async {
    final PageScriptProvider? provider = _pageScripts;
    final Uri? uri = url?.uriValue;
    if (provider == null || uri == null) {
      return;
    }
    try {
      final String? script = provider(uri);
      if (script != null && script.isNotEmpty) {
        await controller.evaluateJavascript(source: script);
      }
    } on Exception {
      // A page that went away, or a provider that threw, never breaks loading.
    }
  }

  @override
  Widget buildTab(TabViewConfig config, TabEventSink sink) {
    return _WebTab(
      key: ValueKey<String>(config.tabId),
      engine: this,
      config: config,
      sink: sink,
    );
  }

  @override
  Future<void> load(String tabId, Uri uri) async {
    await _controllers[tabId]?.loadUrl(
      urlRequest: URLRequest(url: WebUri.uri(uri)),
    );
  }

  @override
  Future<void> goBack(String tabId) async => _controllers[tabId]?.goBack();

  @override
  Future<void> goForward(String tabId) async =>
      _controllers[tabId]?.goForward();

  @override
  Future<void> reload(String tabId) async => _controllers[tabId]?.reload();

  @override
  Future<void> stop(String tabId) async => _controllers[tabId]?.stopLoading();

  @override
  Future<void> dispose(String tabId) async {
    _controllers.remove(tabId);
  }

  @override
  bool isLive(String tabId) => _controllers.containsKey(tabId);

  @override
  Future<Uint8List?> saveState(String tabId) async {
    try {
      return await _controllers[tabId]?.saveState();
    } on Exception {
      return null;
    }
  }

  @override
  Future<Object?> evaluate(String tabId, String script) async {
    try {
      return await _controllers[tabId]?.evaluateJavascript(source: script)
          as Object?;
    } on Exception {
      return null;
    }
  }

  @override
  Future<Uint8List?> takeThumbnail(String tabId) async {
    try {
      return await _controllers[tabId]?.takeScreenshot(
        screenshotConfiguration: ScreenshotConfiguration(
          snapshotWidth: _thumbnailWidth,
          quality: 70,
        ),
      );
    } on Exception {
      return null;
    }
  }

  /// Width of a tab preview in logical pixels.
  static const double _thumbnailWidth = 320;
}

class _WebTab extends StatefulWidget {
  const _WebTab({
    super.key,
    required this.engine,
    required this.config,
    required this.sink,
  });

  final InAppWebViewEngineBase engine;
  final TabViewConfig config;
  final TabEventSink sink;

  @override
  State<_WebTab> createState() => _WebTabState();
}

class _WebTabState extends State<_WebTab> {
  PullToRefreshController? _pull;
  InAppWebViewController? _controller;

  /// Set while a page loaded by address (not restored from state) should be
  /// scrolled to where the tab was left.
  double? _scrollAfterLoad;

  @override
  void initState() {
    super.initState();
    final double y = widget.config.restoreScrollY;
    if (widget.config.initialUrl != null && y > 0) {
      _scrollAfterLoad = y;
    }
  }

  String get _tabId => widget.config.tabId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = AppTheme.of(context);
    _pull ??= PullToRefreshController(
      settings: PullToRefreshSettings(
        color: theme.palette.accent,
        backgroundColor: theme.palette.bgSecondary,
      ),
      onRefresh: () async => _controller?.reload(),
    );
  }

  @override
  void dispose() {
    final InAppWebViewController? mine = _controller;
    if (mine != null && identical(widget.engine._controllers[_tabId], mine)) {
      widget.engine._controllers.remove(_tabId);
    }
    super.dispose();
  }

  /// Brings back a saved history. When the platform cannot, the address is
  /// loaded instead and the scroll position is restored after it loads.
  Future<void> _restoreSavedState(
    InAppWebViewController controller,
    Uint8List state,
  ) async {
    bool restored = false;
    try {
      restored = await controller.restoreState(state);
    } on Exception {
      restored = false;
    }
    if (restored) {
      _scrollAfterLoad = null;
      return;
    }
    final Uri? url = widget.config.initialUrl;
    if (url != null) {
      _scrollAfterLoad = widget.config.restoreScrollY > 0
          ? widget.config.restoreScrollY
          : null;
      await controller.loadUrl(urlRequest: URLRequest(url: WebUri.uri(url)));
    }
  }

  Future<void> _emitNavigationState(
    InAppWebViewController controller,
    Uri? url,
  ) async {
    try {
      final bool back = await controller.canGoBack();
      final bool forward = await controller.canGoForward();
      widget.sink(
        NavigationStateChanged(
          _tabId,
          canGoBack: back,
          canGoForward: forward,
          url: url,
        ),
      );
    } on Exception {
      // The web view went away while we asked; nothing to report.
    }
  }

  Future<void> _emitFavicon(InAppWebViewController controller) async {
    try {
      final List<Favicon> icons = await controller.getFavicons();
      widget.sink(
        FaviconChanged(
          _tabId,
          icons.isEmpty ? null : icons.first.url.toString(),
        ),
      );
    } on Exception {
      // Not every page has an icon.
    }
  }

  @override
  Widget build(BuildContext context) {
    final Uri? initial = widget.config.initialUrl;
    final Uint8List? saved = widget.config.restoredState;
    return InAppWebView(
      // With saved state the view is restored once it exists; loading the
      // address as well would load the page twice.
      initialUrlRequest: initial == null || saved != null
          ? null
          : URLRequest(url: WebUri.uri(initial)),
      initialSettings: widget.engine.settingsFor(widget.config),
      pullToRefreshController: _pull,
      onWebViewCreated: (InAppWebViewController controller) {
        _controller = controller;
        widget.engine._controllers[_tabId] = controller;
        if (saved != null) {
          unawaited(_restoreSavedState(controller, saved));
        }
      },
      onLoadStart: (InAppWebViewController controller, WebUri? url) {
        if (url != null) {
          widget.sink(PageStarted(_tabId, url));
        }
        unawaited(widget.engine._runPageScript(controller, url));
      },
      onLoadStop: (InAppWebViewController controller, WebUri? url) async {
        await _pull?.endRefreshing();
        if (url != null) {
          widget.sink(PageFinished(_tabId, url));
        }
        unawaited(widget.engine._runPageScript(controller, url));
        await _emitNavigationState(controller, url);
        await _emitFavicon(controller);
        final double? scroll = _scrollAfterLoad;
        if (scroll != null) {
          _scrollAfterLoad = null;
          try {
            await controller.evaluateJavascript(
              source: ScrollScripts.restore(scroll),
            );
          } on Exception {
            // The page went away; there is nothing to scroll.
          }
        }
      },
      onProgressChanged: (InAppWebViewController controller, int progress) {
        widget.sink(ProgressChanged(_tabId, progress / 100));
        if (progress >= 100) {
          unawaited(_pull?.endRefreshing());
        }
      },
      onTitleChanged: (InAppWebViewController controller, String? title) {
        widget.sink(TitleChanged(_tabId, title));
      },
      onUpdateVisitedHistory:
          (InAppWebViewController controller, WebUri? url, bool? isReload) {
            unawaited(_emitNavigationState(controller, url));
          },
      shouldOverrideUrlLoading: (
        InAppWebViewController controller,
        NavigationAction action,
      ) => widget.engine.decide(_tabId, action),
      onReceivedError:
          (
            InAppWebViewController controller,
            WebResourceRequest request,
            WebResourceError error,
          ) {
            if (request.isForMainFrame != true || isCancelledLoad(error)) {
              return;
            }
            unawaited(_pull?.endRefreshing());
            widget.sink(ErrorOccurred(_tabId, errorForLoad(error)));
          },
    );
  }
}
