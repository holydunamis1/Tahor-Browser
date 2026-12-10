import 'dart:async';

import '../contracts/browser_engine.dart';
import '../contracts/engine_host.dart';
import '../contracts/fullscreen.dart';
import '../contracts/permissions.dart';
import '../models/js_dialog.dart';
import '../models/permission_decision.dart';
import '../models/site_setting.dart';
import '../models/tab_model.dart';
import '../providers/site_settings_provider.dart';
import '../providers/tabs_provider.dart';
import '../utils/js_dialog_gate.dart';
import 'tab_lifecycle_service.dart';

/// The widgets that talk to the person for the host service. The browser
/// screen supplies them while it is showing; with none attached nothing can
/// be asked, so dialogs are dismissed and permissions refused.
abstract interface class HostPresenter {
  /// Shows a page's dialog. Null when it was dismissed.
  Future<JsDialogResult?> showJsDialog({
    required JsDialogKind kind,
    required String host,
    required String message,
    required String? defaultValue,
    required bool offerPrevent,
  });

  /// Asks whether [host] may use [kind]. Null when it was dismissed.
  Future<PermissionDecision?> askPermission({
    required String host,
    required SitePermissionKind kind,
  });

  /// Shows the PDF at [url] in the PDF viewer.
  void showPdf(Uri url);

  /// Offers what can be done with a long-pressed link or image.
  void showPressMenu(LongPressTarget target);

  /// A tab's page was rebuilt after its renderer was lost.
  void pageRecovered();
}

/// Answers the engine's questions: JavaScript dialogs (through
/// [JsDialogGate]), per-site permissions (stored answer first, then the
/// prompt, then the system's own permission), windows pages open,
/// certificate exceptions, full screen and renderer loss.
class EngineHostService implements EngineHost {
  EngineHostService({
    required this._engine,
    required this._tabs,
    required this._sites,
    required this._permissions,
    required this._fullscreen,
    required this._lifecycle,
    JsDialogGate? gate,
  }) : _gate = gate ?? JsDialogGate() {
    _tabs.addListener(_onTabs);
  }

  final BrowserEngine _engine;
  final TabsProvider _tabs;
  final SiteSettingsProvider _sites;
  final Permissions _permissions;
  final FullscreenController _fullscreen;
  final TabLifecycleService _lifecycle;
  final JsDialogGate _gate;

  HostPresenter? _presenter;

  /// The tab whose page is full screen, if any.
  String? _fullscreenTab;

  /// Stops listening to the tabs.
  void dispose() => _tabs.removeListener(_onTabs);

  /// Full screen belongs to one showing tab: when that tab closes or another
  /// one is shown, the system bars come back.
  void _onTabs() {
    final String? tab = _fullscreenTab;
    if (tab == null) {
      return;
    }
    final TabsState state = _tabs.value;
    if (!state.tabs.any((TabModel t) => t.id == tab) ||
        state.activeTab.id != tab) {
      _fullscreenTab = null;
      unawaited(releaseFullscreen());
    }
  }

  /// Hosts the person chose to continue to despite their certificate, for
  /// this session only.
  final Set<String> _certificateExceptions = <String>{};

  /// Attaches the widgets that talk to the person. Called by the screen when
  /// it appears.
  void attachPresenter(HostPresenter presenter) => _presenter = presenter;

  /// Detaches [presenter] if it is still the one attached.
  void detachPresenter(HostPresenter presenter) {
    if (identical(_presenter, presenter)) {
      _presenter = null;
    }
  }

  /// Lets the person continue to [host] despite its certificate, until the
  /// app closes.
  void allowCertificate(String host) =>
      _certificateExceptions.add(SiteSetting.normalizeHost(host));

  /// The person chose to continue to [host] in [tabId]: the exception is made,
  /// the web view forgets its earlier refusal (or the reload would be refused
  /// again without the app being asked), the warning goes and the page loads.
  Future<void> continueDespiteCertificate(String tabId, String host) async {
    allowCertificate(host);
    await _engine.forgetCertificateDecisions(tabId);
    _tabs.dismissSuggestion(tabId);
    // The refused page never committed, so a reload may reload nothing; the
    // address the tab was going to is loaded instead.
    final TabModel? tab = _tabs.value.tabs
        .where((TabModel t) => t.id == tabId)
        .firstOrNull;
    final Uri? address = tab == null || tab.isBlank
        ? null
        : Uri.tryParse(tab.url);
    if (address == null) {
      _tabs.reload();
    } else {
      unawaited(_engine.load(tabId, address));
    }
  }

  static String? _hostOf(Uri? url) {
    final String? host = url?.host;
    return host == null || host.isEmpty ? null : host;
  }

  @override
  Future<JsDialogResult> showJsDialog(JsDialogRequest request) async {
    final HostPresenter? presenter = _presenter;
    // A page nobody is looking at must not put a dialog over another one.
    if (presenter == null || request.tabId != _tabs.activeTab.id) {
      return JsDialogResult.dismissed;
    }
    if (_gate.isSuppressed(request.tabId)) {
      return JsDialogResult.dismissed;
    }
    final String host = _hostOf(request.url) ?? '';
    final bool offerPrevent = _gate.offersPrevent(request.tabId);
    _gate.recordShown(request.tabId);
    try {
      final JsDialogResult? result = await presenter.showJsDialog(
        kind: request.kind,
        host: host,
        message: request.message,
        defaultValue: request.defaultValue,
        offerPrevent: offerPrevent,
      );
      if (result == null) {
        return JsDialogResult.dismissed;
      }
      if (result.prevent) {
        _gate.suppress(request.tabId);
      }
      return result;
    } on Exception {
      return JsDialogResult.dismissed;
    }
  }

  @override
  Future<bool> openWindow(NewWindowRequest request) async {
    if (!request.hasGesture) {
      return false;
    }
    return _tabs.openWindowTab(
          openerTabId: request.openerTabId,
          windowId: request.windowId,
          url: request.url,
        ) !=
        null;
  }

  @override
  void closeWindow(String tabId) => _tabs.closeWindowTab(tabId);

  @override
  Future<Set<SitePermissionKind>> requestPermissions(PermissionAsk ask) async {
    final String? host = _hostOf(ask.origin);
    if (host == null || ask.kinds.isEmpty) {
      return const <SitePermissionKind>{};
    }
    final Set<SitePermissionKind> granted = <SitePermissionKind>{};
    for (final SitePermissionKind kind in ask.kinds.toSet()) {
      if (await _sitesAllows(host, kind, ask.tabId) &&
          await _systemAllows(kind)) {
        granted.add(kind);
      }
    }
    return granted;
  }

  /// The site's answer for [kind]: the stored one, or the person's answer to
  /// the prompt (stored when they asked for that).
  Future<bool> _sitesAllows(
    String host,
    SitePermissionKind kind,
    String tabId,
  ) async {
    final SitePermission stored = _sites.forHost(host).permissionFor(kind);
    switch (stored) {
      case SitePermission.allow:
        return true;
      case SitePermission.deny:
        return false;
      case SitePermission.ask:
        break;
    }
    final HostPresenter? presenter = _presenter;
    if (presenter == null || tabId != _tabs.activeTab.id) {
      return false;
    }
    final PermissionDecision? decision;
    try {
      decision = await presenter.askPermission(host: host, kind: kind);
    } on Exception {
      return false;
    }
    if (decision == null) {
      return false;
    }
    final bool allow = decision.allow;
    if (decision.remember) {
      await _sites.update(
        host,
        (SiteSetting s) => s.withPermission(
          kind,
          allow ? SitePermission.allow : SitePermission.deny,
        ),
      );
    }
    return allow;
  }

  /// The system's own permission, asked for when the site has been allowed.
  Future<bool> _systemAllows(SitePermissionKind kind) async {
    try {
      OsPermissionStatus status = await _permissions.status(kind);
      if (status == OsPermissionStatus.denied) {
        status = await _permissions.request(kind);
      }
      return status == OsPermissionStatus.granted;
    } on Exception {
      return false;
    }
  }

  @override
  bool isCertificateAllowed(Uri url) {
    final String? host = _hostOf(url);
    return host != null &&
        _certificateExceptions.contains(SiteSetting.normalizeHost(host));
  }

  @override
  void certificateRefused(String tabId, Uri url, String detail) =>
      _tabs.showCertificateProblem(tabId, url, detail);

  @override
  void openPdf(String tabId, Uri url) {
    final TabModel? tab = _tabs.value.tabs
        .where((TabModel t) => t.id == tabId)
        .firstOrNull;
    // Only the tab being looked at may open the viewer over the screen.
    if (tab == null || tab.id != _tabs.activeTab.id) {
      return;
    }
    _presenter?.showPdf(url);
  }

  @override
  void longPressed(LongPressTarget target) {
    if (target.tabId == _tabs.activeTab.id) {
      _presenter?.showPressMenu(target);
    }
  }

  @override
  void pageStarted(String tabId) => _gate.reset(tabId);

  @override
  void fullscreenChanged(String tabId, {required bool isFullscreen}) {
    _fullscreenTab = isFullscreen ? tabId : null;
    unawaited(isFullscreen ? _fullscreen.enter() : _fullscreen.exit());
  }

  @override
  void rendererLost(String tabId, {required bool didCrash}) {
    final TabModel? tab = _tabs.value.tabs
        .where((TabModel t) => t.id == tabId)
        .firstOrNull;
    if (tab == null) {
      return;
    }
    unawaited(
      _lifecycle.recover(tabId).then((_) => _presenter?.pageRecovered()),
    );
  }

  /// Gives back what full screen took, for when the app is paused or the
  /// screen goes away while a page is full screen.
  Future<void> releaseFullscreen() async {
    if (_fullscreen.isFullscreen) {
      await _fullscreen.exit();
    }
  }
}
