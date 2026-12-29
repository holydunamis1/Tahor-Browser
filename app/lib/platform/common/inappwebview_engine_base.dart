import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/contracts/browser_engine.dart';
import '../../core/contracts/engine_host.dart';
import '../../core/contracts/external_launcher.dart';
import '../../core/error/error_taxonomy.dart';
import '../../core/models/js_dialog.dart';
import '../../core/models/site_setting.dart';
import '../../core/scripts/scroll_capture_script.dart';
import '../../core/theme/theme_builder.dart';
import '../../core/scripts/blob_capture_script.dart';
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

/// The permissions a page's resource request asks the person about. Only
/// camera and microphone are offered. Protected media is granted without
/// asking (see [permissionResponseFor]); every other resource (MIDI, sensors)
/// is never granted.
@visibleForTesting
List<SitePermissionKind> permissionKindsFor(
  Iterable<PermissionResourceType> resources,
) {
  final List<SitePermissionKind> kinds = <SitePermissionKind>[];
  void add(SitePermissionKind kind) {
    if (!kinds.contains(kind)) {
      kinds.add(kind);
    }
  }

  for (final PermissionResourceType resource in resources) {
    if (resource == PermissionResourceType.CAMERA) {
      add(SitePermissionKind.camera);
    } else if (resource == PermissionResourceType.MICROPHONE) {
      add(SitePermissionKind.microphone);
    } else if (resource == PermissionResourceType.CAMERA_AND_MICROPHONE) {
      add(SitePermissionKind.camera);
      add(SitePermissionKind.microphone);
    }
  }
  return kinds;
}

/// The plugin's answer to a resource request when [granted] kinds were
/// allowed. Protected media (DRM playback) is allowed except in private tabs. Android can grant some of the resources; iOS asks for camera and
/// microphone together and cannot, so a partial answer is a refusal there.
@visibleForTesting
PermissionResponse permissionResponseFor(
  List<PermissionResourceType> requested,
  Set<SitePermissionKind> granted, {
  bool protectedMedia = true,
}) {
  final List<PermissionResourceType> allowed = <PermissionResourceType>[];
  for (final PermissionResourceType resource in requested) {
    if (resource == PermissionResourceType.PROTECTED_MEDIA_ID &&
        protectedMedia) {
      allowed.add(resource);
    } else if (resource == PermissionResourceType.CAMERA &&
        granted.contains(SitePermissionKind.camera)) {
      allowed.add(resource);
    } else if (resource == PermissionResourceType.MICROPHONE &&
        granted.contains(SitePermissionKind.microphone)) {
      allowed.add(resource);
    } else if (resource == PermissionResourceType.CAMERA_AND_MICROPHONE &&
        granted.contains(SitePermissionKind.camera) &&
        granted.contains(SitePermissionKind.microphone)) {
      allowed.add(resource);
    }
  }
  return PermissionResponse(
    resources: allowed,
    action: allowed.isEmpty
        ? PermissionResponseAction.DENY
        : PermissionResponseAction.GRANT,
  );
}

/// A window request the engine passes on. Android says whether a tap caused
/// it; iOS says nothing (WebKit only asks for windows a page opened, and
/// pages cannot open them without a tap while
/// `javaScriptCanOpenWindowsAutomatically` is off). So only an explicit "no
/// tap" is refused.
@visibleForTesting
NewWindowRequest newWindowRequestFor(
  String openerTabId,
  CreateWindowAction action,
) {
  return NewWindowRequest(
    openerTabId: openerTabId,
    windowId: action.windowId,
    url: action.request.url?.uriValue,
    hasGesture: action.hasGesture != false,
  );
}

/// What a long press landed on, or null when there is nothing to offer (text,
/// empty space, or an address that is not a web page). [focusHref] is asked
/// only for an image that is also a link, where the hit test names the image.
@visibleForTesting
Future<LongPressTarget?> longPressTargetFor(
  String tabId,
  InAppWebViewHitTestResult result,
  Future<Uri?> Function() focusHref,
) async {
  Uri? web(Uri? uri) =>
      uri != null && (uri.isScheme('http') || uri.isScheme('https'))
      ? uri
      : null;
  final Uri? extra = web(Uri.tryParse(result.extra ?? ''));
  final InAppWebViewHitTestResultType? type = result.type;
  Uri? link;
  Uri? image;
  if (type == InAppWebViewHitTestResultType.SRC_ANCHOR_TYPE) {
    link = extra;
  } else if (type == InAppWebViewHitTestResultType.IMAGE_TYPE) {
    image = extra;
  } else if (type == InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE) {
    image = extra;
    link = web(await focusHref());
  }
  if (link == null && image == null) {
    return null;
  }
  return LongPressTarget(tabId: tabId, link: link, image: image);
}

/// The history entries of a plugin back/forward list. Entries without an
/// address are left out; the indexes stay those of the whole list.
@visibleForTesting
List<HistoryEntry> historyEntriesFor(WebHistory? history) {
  final List<WebHistoryItem> items = history?.list ?? const <WebHistoryItem>[];
  final int current = history?.currentIndex ?? -1;
  return <HistoryEntry>[
    for (int i = 0; i < items.length; i++)
      if (items[i].url case final WebUri url)
        HistoryEntry(
          index: i,
          url: url.uriValue,
          title: items[i].title ?? '',
          isCurrent: i == current,
        ),
  ];
}

/// The certificate problem as a line the person can read.
@visibleForTesting
String certificateDetail(ServerTrustChallenge challenge) {
  final String? message = challenge.protectionSpace.sslError?.message;
  return message == null || message.isEmpty
      ? challenge.protectionSpace.host
      : message;
}

/// The address a certificate challenge is about.
@visibleForTesting
Uri certificateUrl(ServerTrustChallenge challenge) {
  final URLProtectionSpace space = challenge.protectionSpace;
  final int? port = space.port;
  return Uri(
    scheme: space.protocol == null || space.protocol!.isEmpty
        ? 'https'
        : space.protocol,
    host: space.host,
    port: port == null || port <= 0 || port == 443 ? null : port,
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
  final Map<String, FindInteractionController> _finders =
      <String, FindInteractionController>{};
  NavigationPolicy? _policy;
  EngineHost? _host;
  SiteBehaviorResolver? _siteBehavior;

  /// What each tab's view is set up for right now.
  final Map<String, SiteBehavior> _appliedBehavior = <String, SiteBehavior>{};
  String? _defaultUserAgent;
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

  /// Sets [settings] for the mobile or desktop version of a site. Android
  /// changes the user agent; iPhone asks WebKit for the desktop content mode.
  @protected
  Future<void> configureDesktop(
    InAppWebViewSettings settings,
    bool desktop,
  ) async {}

  /// JavaScript added at document start while the desktop version is chosen,
  /// or null when the platform needs none.
  @protected
  String? get desktopScript => null;

  /// The web view's own user agent, asked for once.
  @protected
  Future<String> defaultUserAgent() async =>
      _defaultUserAgent ??= await InAppWebViewController.getDefaultUserAgent();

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
      // Without this the web view takes the whole app down when its renderer
      // is lost; with it the engine is told and the tab is rebuilt.
      useOnRenderProcessGone: true,
      // A file the web view cannot show is reported to the app, which saves
      // it (see `DownloadService`); without this it is silently dropped.
      useOnDownloadStart: true,
    );
    if (applyContentRules && _blockers.isNotEmpty) {
      settings.contentBlockers = _blockers;
    }
    final Uri? first = config.initialUrl;
    if (first != null && _siteBehavior != null) {
      // JavaScript can be right from the first byte. The desktop version
      // needs the user agent asked for first, so a site remembered as desktop
      // is set up when its page starts (see _ensureBehavior).
      final bool js = _wanted(first).javaScript;
      settings.javaScriptEnabled = js;
      // Only the first time: this runs on every rebuild of the tab, and the
      // record must say what the live view is set up for, not be reset.
      _appliedBehavior.putIfAbsent(
        config.tabId,
        () => SiteBehavior(javaScript: js),
      );
    }
    configureSettings(settings, config);
    return settings;
  }

  @override
  void setNavigationPolicy(NavigationPolicy policy) => _policy = policy;

  @override
  void setHost(EngineHost? host) => _host = host;

  @override
  Future<void> forgetCertificateDecisions(String tabId) async {
    try {
      await _controllers[tabId]?.clearSslPreferences();
    } on Exception {
      // The platform keeps nothing to forget.
    }
  }

  /// A page's JavaScript dialog, answered by the host. Without a host the
  /// dialog is dismissed. The plugin would show its own native dialog unless
  /// the response says the client handled it, so it always does.
  Future<JsDialogResult> _dialog(
    String tabId,
    JsDialogKind kind,
    WebUri? url,
    String? message,
    String? defaultValue,
  ) async {
    final EngineHost? host = _host;
    if (host == null) {
      return JsDialogResult.dismissed;
    }
    try {
      return await host.showJsDialog(
        JsDialogRequest(
          tabId: tabId,
          kind: kind,
          url: url?.uriValue,
          message: message ?? '',
          defaultValue: defaultValue,
        ),
      );
    } on Exception {
      return JsDialogResult.dismissed;
    }
  }

  Future<Set<SitePermissionKind>> _permissions(
    String tabId,
    Uri? origin,
    List<SitePermissionKind> kinds,
  ) async {
    final EngineHost? host = _host;
    if (host == null || kinds.isEmpty) {
      return const <SitePermissionKind>{};
    }
    try {
      return await host.requestPermissions(
        PermissionAsk(tabId: tabId, origin: origin, kinds: kinds),
      );
    } on Exception {
      return const <SitePermissionKind>{};
    }
  }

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
        final InAppWebViewController? controller = _controllers[tabId];
        if (controller != null && request.isMainFrame) {
          await _prepare(tabId, controller, request.uri);
        }
      case BlockNavigation():
        break;
      case OpenPdf(:final Uri uri):
        _host?.openPdf(tabId, uri);
      case OpenExternally(:final Uri uri):
        unawaited(_openExternally(tabId, uri));
      case RedirectNavigation(:final Uri uri):
        final InAppWebViewController? controller = _controllers[tabId];
        if (controller != null) {
          await _prepare(tabId, controller, uri);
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
  void setSiteBehaviorResolver(SiteBehaviorResolver? resolver) =>
      _siteBehavior = resolver;

  SiteBehavior _wanted(Uri uri) {
    try {
      return _siteBehavior?.call(uri) ?? const SiteBehavior();
    } on Exception {
      return const SiteBehavior();
    }
  }

  /// Sets [controller] up as [uri] is to be treated. True when that changed
  /// something. Never throws: a view that cannot be changed loads as it is.
  Future<bool> _prepare(
    String tabId,
    InAppWebViewController controller,
    Uri uri,
  ) async {
    if (_siteBehavior == null) {
      return false;
    }
    final SiteBehavior want = _wanted(uri);
    final SiteBehavior have = _appliedBehavior[tabId] ?? const SiteBehavior();
    if (want == have) {
      return false;
    }
    try {
      final InAppWebViewSettings? current = await controller.getSettings();
      if (current == null) {
        return false;
      }
      current.javaScriptEnabled = want.javaScript;
      if (want.desktop != have.desktop) {
        await configureDesktop(current, want.desktop);
      }
      await controller.setSettings(settings: current);
      if (want.desktop != have.desktop) {
        await _syncDesktopScript(controller, want.desktop);
      }
      _appliedBehavior[tabId] = want;
      return true;
    } on Exception {
      return false;
    }
  }

  Future<void> _syncDesktopScript(
    InAppWebViewController controller,
    bool desktop,
  ) async {
    final String? source = desktopScript;
    if (source == null) {
      return;
    }
    await controller.removeUserScriptsByGroupName(groupName: _desktopGroup);
    if (desktop) {
      await controller.addUserScript(
        userScript: UserScript(
          groupName: _desktopGroup,
          source: source,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      );
    }
  }

  static const String _desktopGroup = 'tahor-desktop';

  /// A page started that the view is not set up for (back or forward to
  /// another site, a redirect): set it up and load the page again.
  Future<void> _ensureBehavior(
    String tabId,
    InAppWebViewController controller,
    Uri uri,
  ) async {
    if (await _prepare(tabId, controller, uri)) {
      await controller.reload();
    }
  }

  @override
  Future<void> refreshSiteBehavior(String tabId) async {
    final InAppWebViewController? controller = _controllers[tabId];
    if (controller == null) {
      return;
    }
    final Uri? uri = (await controller.getUrl())?.uriValue;
    if (uri == null) {
      return;
    }
    await _ensureBehavior(tabId, controller, uri);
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

  /// [uri] as the policy wants it loaded: upgraded to https when it says so,
  /// null when it must not load at all. A policy that throws changes nothing.
  Uri? _addressAfterPolicy(String tabId, Uri uri) {
    final NavigationPolicy? policy = _policy;
    if (policy == null) {
      return uri;
    }
    try {
      final NavigationDecision decision = policy(
        NavigationRequest(
          tabId: tabId,
          uri: uri,
          isMainFrame: true,
          hasGesture: true,
        ),
      );
      return switch (decision) {
        BlockNavigation() => null,
        OpenPdf(uri: final Uri pdf) => _showPdf(tabId, pdf),
        RedirectNavigation(uri: final Uri redirected) => redirected,
        AllowNavigation() || OpenExternally() => uri,
      };
    } on Exception {
      return uri;
    }
  }

  /// A typed address that is a PDF: nothing is loaded, the viewer opens. This
  /// runs while a view is being built (the address is checked in `build`), and
  /// a route cannot be pushed during a build, so the host hears of it just
  /// after.
  Uri? _showPdf(String tabId, Uri uri) {
    scheduleMicrotask(() => _host?.openPdf(tabId, uri));
    return null;
  }

  @override
  Future<void> load(String tabId, Uri uri) async {
    final InAppWebViewController? controller = _controllers[tabId];
    if (controller == null) {
      return;
    }
    // A typed address does not pass through shouldOverrideUrlLoading, so the
    // policy is asked here.
    final Uri? target = _addressAfterPolicy(tabId, uri);
    if (target == null) {
      return;
    }
    await _prepare(tabId, controller, target);
    await controller.loadUrl(urlRequest: URLRequest(url: WebUri.uri(target)));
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
  Future<void> findAll(String tabId, String query) async {
    if (query.isEmpty) {
      return clearMatches(tabId);
    }
    await _quietly(() async => _finders[tabId]?.findAll(find: query));
  }

  @override
  Future<void> findNext(String tabId, {required bool forward}) =>
      _quietly(() async => _finders[tabId]?.findNext(forward: forward));

  @override
  Future<void> clearMatches(String tabId) =>
      _quietly(() async => _finders[tabId]?.clearMatches());

  @override
  Future<void> printPage(String tabId) =>
      _quietly(() async => _controllers[tabId]?.printCurrentPage());

  @override
  Future<List<HistoryEntry>> backForwardList(String tabId) async {
    try {
      return historyEntriesFor(
        await _controllers[tabId]?.getCopyBackForwardList(),
      );
    } on Exception {
      return const <HistoryEntry>[];
    }
  }

  @override
  Future<void> goToIndex(String tabId, int index) => _quietly(() async {
    final InAppWebViewController? controller = _controllers[tabId];
    if (controller == null) {
      return;
    }
    // Worked out now: the history may have moved since the list was shown.
    final WebHistory? history = await controller.getCopyBackForwardList();
    final int? current = history?.currentIndex;
    if (current != null && index != current) {
      await controller.goBackOrForward(steps: index - current);
    }
  });

  /// Runs something on a view that may be going away.
  Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action();
    } on Exception {
      // The view is gone; there is nothing to do.
    }
  }

  @override
  Future<void> dispose(String tabId) async {
    _finders.remove(tabId);
    _controllers.remove(tabId);
    _appliedBehavior.remove(tabId);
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

  /// Find in page for this view. `isFindInteractionEnabled` stays off so
  /// iPhone reports counts to the app instead of showing its own find bar.
  late final FindInteractionController _finder = FindInteractionController(
    onFindResultReceived:
        (_, int activeMatchOrdinal, int numberOfMatches, bool isDoneCounting) =>
            widget.sink(
              FindResult(
                _tabId,
                activeMatch: activeMatchOrdinal,
                totalMatches: numberOfMatches,
                isDone: isDoneCounting,
              ),
            ),
  );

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

  /// The address the view first loads, after the policy (an http address
  /// is upgraded). Worked out once, because asking the policy has effects.
  late final Uri? _initialAddress = widget.config.initialUrl == null
      ? null
      : widget.engine._addressAfterPolicy(_tabId, widget.config.initialUrl!);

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

  /// Ends the pull-to-refresh spinner. A load event can arrive after the view
  /// was disposed, and the controller refuses to be used then.
  Future<void> _endRefreshing() async {
    if (mounted) {
      await _pull?.endRefreshing();
    }
  }

  @override
  void dispose() {
    final InAppWebViewController? mine = _controller;
    if (mine != null && identical(widget.engine._controllers[_tabId], mine)) {
      widget.engine._controllers.remove(_tabId);
      widget.engine._finders.remove(_tabId);
      widget.engine._appliedBehavior.remove(_tabId);
    }
    super.dispose();
  }

  /// Brings back a saved history. When the platform cannot, the address is
  /// loaded instead and the scroll position is restored after it loads.
  Future<void> _restoreSavedState(
    InAppWebViewController controller,
    Uint8List state,
  ) async {
    final Uri? first = widget.config.initialUrl;
    if (first != null) {
      await widget.engine._prepare(_tabId, controller, first);
    }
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
    final Uri? url = _initialAddress;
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
    // A disposed controller throws an assertion, not an exception, so every
    // call is preceded by a check that the view is still there.
    if (!mounted) {
      return;
    }
    try {
      final bool back = await controller.canGoBack();
      if (!mounted) {
        return;
      }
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
    if (!mounted) {
      return;
    }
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

  /// A message from the page script that sends blobs. Only the main frame is
  /// answered; anything else is told to stop.
  Future<String> _onBlobMessage(JavaScriptHandlerFunctionData data) async {
    if (!data.isMainFrame || data.args.isEmpty) {
      return 'abort';
    }
    return await widget.engine._host?.blobMessage(_tabId, data.args.first) ??
        'abort';
  }

  /// The web view cannot show a file: pass it to the app to save.
  Future<void> _onDownloadStarting(
    InAppWebViewController controller,
    DownloadStartRequest request,
  ) async {
    String? agent = request.userAgent;
    if (agent == null) {
      // iPhone does not say; the page does.
      try {
        agent = await controller.evaluateJavascript(
          source: 'navigator.userAgent',
        ) as String?;
      } on Exception {
        agent = null;
      }
    }
    final int size = request.contentLength;
    await widget.engine._host?.downloadRequested(
      _tabId,
      DownloadOffer(
        url: request.url.uriValue,
        userAgent: agent,
        mimeType: request.mimeType,
        contentLength: size > 0 ? size : null,
        suggestedFilename: request.suggestedFilename,
      ),
    );
  }

  /// The last real page (not the blank one a window starts as) reported as
  /// started, and whether a real page has been reported as finished.
  String? _startedUrl;
  bool _finished = false;

  static bool _isBlank(WebUri? url) {
    final String text = url?.toString() ?? '';
    return text.isEmpty || text == 'about:blank';
  }

  void _handleLoadStart(InAppWebViewController controller, WebUri? url) {
    if (url != null) {
      if (!_isBlank(url)) {
        _startedUrl = url.toString();
        _finished = false;
      }
      widget.engine._host?.pageStarted(_tabId);
      widget.sink(PageStarted(_tabId, url));
      unawaited(
        widget.engine._ensureBehavior(_tabId, controller, url.uriValue),
      );
    }
    unawaited(widget.engine._runPageScript(controller, url));
  }

  Future<void> _handleLoadStop(
    InAppWebViewController controller,
    WebUri? url,
  ) async {
    await _endRefreshing();
    if (!mounted) {
      return;
    }
    if (url != null) {
      if (!_isBlank(url)) {
        _finished = true;
      }
      widget.sink(PageFinished(_tabId, url));
    }
    unawaited(widget.engine._runPageScript(controller, url));
    await _emitNavigationState(controller, url);
    await _emitFavicon(controller);
    final double? scroll = _scrollAfterLoad;
    if (scroll != null && mounted) {
      _scrollAfterLoad = null;
      try {
        await controller.evaluateJavascript(
          source: ScrollScripts.restore(scroll),
        );
      } on Exception {
        // The page went away; there is nothing to scroll.
      }
    }
  }

  /// A window a page opened starts loading as soon as its view exists, which
  /// can be before this side is listening, so the web view's first reports
  /// can be lost and the tab would stay blank. Until a real page has been
  /// reported as finished, what the view shows is read back every quarter of
  /// a second, for up to fifteen seconds, and reported as if it had just
  /// happened.
  Future<void> _catchUpWindow(InAppWebViewController controller) async {
    for (int i = 0; i < 60; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted || _finished) {
        return;
      }
      try {
        final WebUri? url = await controller.getUrl();
        if (url == null || _isBlank(url)) {
          continue;
        }
        if (!mounted || _finished) {
          return;
        }
        if (_startedUrl != url.toString()) {
          _handleLoadStart(controller, url);
        }
        if (await controller.isLoading()) {
          continue;
        }
        if (!mounted || _finished) {
          return;
        }
        await _handleLoadStop(controller, url);
        if (!mounted) {
          return;
        }
        widget.sink(TitleChanged(_tabId, await controller.getTitle()));
        return;
      } on Exception {
        // The view may not be ready to answer yet; ask again.
        continue;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final Uri? initial = _initialAddress;
    final Uint8List? saved = widget.config.restoredState;
    final int? window = widget.config.windowId;
    return InAppWebView(
      // A window a page opened is loaded by the page's own request; with
      // saved state the view is restored once it exists. Loading the address
      // as well would load the page twice.
      windowId: window,
      initialUrlRequest: window != null || initial == null || saved != null
          ? null
          : URLRequest(url: WebUri.uri(initial)),
      initialSettings: widget.engine.settingsFor(widget.config),
      pullToRefreshController: _pull,
      findInteractionController: _finder,
      // Catches blob and data links and forms that answer with a file. Main
      // frame only: an embedded frame has no business saving files.
      initialUserScripts: UnmodifiableListView<UserScript>(<UserScript>[
        UserScript(
          source: blobCaptureScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: true,
        ),
      ]),
      onDownloadStarting:
          (
            InAppWebViewController controller,
            DownloadStartRequest request,
          ) async {
            await _onDownloadStarting(controller, request);
            return null;
          },
      onWebViewCreated: (InAppWebViewController controller) {
        _controller = controller;
        widget.engine._controllers[_tabId] = controller;
        widget.engine._finders[_tabId] = _finder;
        controller.addJavaScriptHandler(
          handlerName: blobHandlerName,
          callback: _onBlobMessage,
        );
        if (saved != null) {
          unawaited(_restoreSavedState(controller, saved));
        }
        if (window != null) {
          unawaited(_catchUpWindow(controller));
        }
      },
      onLoadStart: _handleLoadStart,
      onLoadStop: _handleLoadStop,
      onProgressChanged: (InAppWebViewController controller, int progress) {
        widget.sink(ProgressChanged(_tabId, progress / 100));
        if (progress >= 100) {
          unawaited(_endRefreshing());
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
      onCreateWindow:
          (InAppWebViewController controller, CreateWindowAction action) async {
            final EngineHost? host = widget.engine._host;
            if (host == null) {
              return false;
            }
            try {
              return await host.openWindow(newWindowRequestFor(_tabId, action));
            } on Exception {
              return false;
            }
          },
      onLongPressHitTestResult:
          (
            InAppWebViewController controller,
            InAppWebViewHitTestResult result,
          ) async {
            final LongPressTarget?
            target = await longPressTargetFor(_tabId, result, () async {
              try {
                return (await controller.requestFocusNodeHref())?.url?.uriValue;
              } on Exception {
                return null;
              }
            });
            if (target != null) {
              widget.engine._host?.longPressed(target);
            }
          },
      onCloseWindow: (InAppWebViewController controller) =>
          widget.engine._host?.closeWindow(_tabId),
      onJsAlert:
          (InAppWebViewController controller, JsAlertRequest request) async {
            await widget.engine._dialog(
              _tabId,
              JsDialogKind.alert,
              request.url,
              request.message,
              null,
            );
            return JsAlertResponse(handledByClient: true);
          },
      onJsConfirm:
          (InAppWebViewController controller, JsConfirmRequest request) async {
            final JsDialogResult result = await widget.engine._dialog(
              _tabId,
              JsDialogKind.confirm,
              request.url,
              request.message,
              null,
            );
            return JsConfirmResponse(
              handledByClient: true,
              action: result.accepted
                  ? JsConfirmResponseAction.CONFIRM
                  : JsConfirmResponseAction.CANCEL,
            );
          },
      onJsPrompt:
          (InAppWebViewController controller, JsPromptRequest request) async {
            final JsDialogResult result = await widget.engine._dialog(
              _tabId,
              JsDialogKind.prompt,
              request.url,
              request.message,
              request.defaultValue,
            );
            return JsPromptResponse(
              handledByClient: true,
              value: result.text ?? '',
              action: result.accepted
                  ? JsPromptResponseAction.CONFIRM
                  : JsPromptResponseAction.CANCEL,
            );
          },
      onPermissionRequest:
          (InAppWebViewController controller, PermissionRequest request) async {
            final Set<SitePermissionKind> granted = await widget.engine
                ._permissions(
                  _tabId,
                  request.origin.uriValue,
                  permissionKindsFor(request.resources),
                );
            return permissionResponseFor(
              request.resources,
              granted,
              protectedMedia: !widget.config.isIncognito,
            );
          },
      onGeolocationPermissionsShowPrompt:
          (InAppWebViewController controller, String origin) async {
            final Set<SitePermissionKind> granted = await widget.engine
                ._permissions(
                  _tabId,
                  Uri.tryParse(origin),
                  <SitePermissionKind>[SitePermissionKind.location],
                );
            // Never retained by the web view: every request comes back here,
            // where the stored answer for the site decides.
            return GeolocationPermissionShowPromptResponse(
              origin: origin,
              allow: granted.contains(SitePermissionKind.location),
              retain: false,
            );
          },
      onEnterFullscreen: (InAppWebViewController controller) =>
          widget.engine._host?.fullscreenChanged(_tabId, isFullscreen: true),
      onExitFullscreen: (InAppWebViewController controller) =>
          widget.engine._host?.fullscreenChanged(_tabId, isFullscreen: false),
      onReceivedServerTrustAuthRequest:
          (
            InAppWebViewController controller,
            ServerTrustChallenge challenge,
          ) async {
            final EngineHost? host = widget.engine._host;
            final Uri url = certificateUrl(challenge);
            if (host != null && host.isCertificateAllowed(url)) {
              return ServerTrustAuthResponse(
                action: ServerTrustAuthResponseAction.PROCEED,
              );
            }
            // Never a silent bypass: the page does not load, and the tab
            // offers the warning page, where the person may continue.
            host?.certificateRefused(_tabId, url, certificateDetail(challenge));
            return ServerTrustAuthResponse(
              action: ServerTrustAuthResponseAction.CANCEL,
            );
          },
      // The web view's own warning page, with reporting to Google off.
      onSafeBrowsingHit:
          (
            InAppWebViewController controller,
            WebUri url,
            SafeBrowsingThreat? threatType,
          ) async => SafeBrowsingResponse(
            report: false,
            action: SafeBrowsingResponseAction.SHOW_INTERSTITIAL,
          ),
      onRenderProcessGone: (
        InAppWebViewController controller,
        RenderProcessGoneDetail detail,
      ) => widget.engine._host?.rendererLost(_tabId, didCrash: detail.didCrash),
      onWebContentProcessDidTerminate: (InAppWebViewController controller) =>
          widget.engine._host?.rendererLost(_tabId, didCrash: true),
      onReceivedHttpError:
          (
            InAppWebViewController controller,
            WebResourceRequest request,
            WebResourceResponse response,
          ) {
            final int? status = response.statusCode;
            if (request.isForMainFrame != true || status == null) {
              return;
            }
            widget.sink(
              HttpErrorReceived(
                _tabId,
                url: request.url.uriValue,
                statusCode: status,
                isMainFrame: true,
              ),
            );
          },
      onReceivedError:
          (
            InAppWebViewController controller,
            WebResourceRequest request,
            WebResourceError error,
          ) {
            if (request.isForMainFrame != true || isCancelledLoad(error)) {
              return;
            }
            unawaited(_endRefreshing());
            widget.sink(ErrorOccurred(_tabId, errorForLoad(error)));
          },
    );
  }
}
