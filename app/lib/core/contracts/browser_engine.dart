import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../error/error_taxonomy.dart';
import 'engine_host.dart';
import '../models/tab_model.dart';

/// What a tab view is built from.
@immutable
class TabViewConfig {
  const TabViewConfig({
    required this.tabId,
    this.initialUrl,
    this.isIncognito = false,
    this.viewMode = TabViewMode.mobile,
    this.restoredState,
    this.restoreScrollY = 0,
    this.windowId,
  });

  final String tabId;

  /// Set for a tab that is a window a page opened. The view is built as that
  /// window and loads nothing itself.
  final int? windowId;

  /// Loaded when the view appears; null for a blank tab.
  final Uri? initialUrl;
  final bool isIncognito;
  final TabViewMode viewMode;

  /// A web view state saved earlier by [BrowserEngine.saveState]. When it is
  /// given the engine restores the tab's whole history from it. When it cannot
  /// be restored the engine loads [initialUrl] and scrolls to [restoreScrollY].
  final Uint8List? restoredState;

  /// Where to scroll after a plain reload of [initialUrl], in logical pixels.
  final double restoreScrollY;
}

/// A navigation the engine is about to perform.
@immutable
class NavigationRequest {
  const NavigationRequest({
    required this.tabId,
    required this.uri,
    required this.isMainFrame,
    this.hasGesture = false,
  });

  final String tabId;
  final Uri uri;
  final bool isMainFrame;

  /// True when the person caused it (a tap), false for scripts and redirects.
  final bool hasGesture;
}

/// What to do with a [NavigationRequest].
sealed class NavigationDecision {
  const NavigationDecision();
}

/// Let the web view load it.
final class AllowNavigation extends NavigationDecision {
  const AllowNavigation();
}

/// Do nothing.
final class BlockNavigation extends NavigationDecision {
  const BlockNavigation();
}

/// Hand [uri] to another app or the system browser instead.
final class OpenExternally extends NavigationDecision {
  const OpenExternally(this.uri);

  final Uri uri;
}

/// Load [uri] instead (for example the https version of an address).
/// The address is a PDF. The web view does not load it; the PDF viewer opens
/// it instead.
final class OpenPdf extends NavigationDecision {
  const OpenPdf(this.uri);

  final Uri uri;
}

final class RedirectNavigation extends NavigationDecision {
  const RedirectNavigation(this.uri);

  final Uri uri;
}

/// Asked before every navigation. Must be fast and must not throw.
typedef NavigationPolicy = NavigationDecision Function(
  NavigationRequest request,
);

/// Something that happened in a tab. The tab provider consumes these.
sealed class TabEvent {
  const TabEvent(this.tabId);

  final String tabId;
}

final class PageStarted extends TabEvent {
  const PageStarted(super.tabId, this.url);

  final Uri url;
}

/// Load progress from 0 to 1.
final class ProgressChanged extends TabEvent {
  const ProgressChanged(super.tabId, this.progress);

  final double progress;
}

final class PageFinished extends TabEvent {
  const PageFinished(super.tabId, this.url);

  final Uri url;
}

final class TitleChanged extends TabEvent {
  const TitleChanged(super.tabId, this.title);

  final String? title;
}

final class FaviconChanged extends TabEvent {
  const FaviconChanged(super.tabId, this.faviconUrl);

  final String? faviconUrl;
}

/// The server answered a page request with an error status (a 4xx or 5xx).
final class HttpErrorReceived extends TabEvent {
  const HttpErrorReceived(
    super.tabId, {
    required this.url,
    required this.statusCode,
    required this.isMainFrame,
  });

  final Uri url;
  final int statusCode;
  final bool isMainFrame;
}

final class NavigationStateChanged extends TabEvent {
  const NavigationStateChanged(
    super.tabId, {
    required this.canGoBack,
    required this.canGoForward,
    this.url,
  });

  final bool canGoBack;
  final bool canGoForward;

  /// The address now showing, when known.
  final Uri? url;
}

final class ErrorOccurred extends TabEvent {
  const ErrorOccurred(super.tabId, this.error, {this.isMainFrame = true});

  final AppError error;

  /// False for a failed image or script; only main-frame errors replace the
  /// page with an error view.
  final bool isMainFrame;
}

/// Where a find-in-page search stands.
final class FindResult extends TabEvent {
  const FindResult(
    super.tabId, {
    required this.activeMatch,
    required this.totalMatches,
    required this.isDone,
  });

  /// The highlighted match, counted from zero.
  final int activeMatch;
  final int totalMatches;

  /// False while the web view is still counting.
  final bool isDone;
}

/// One page in a tab's back/forward history.
@immutable
class HistoryEntry {
  const HistoryEntry({
    required this.index,
    required this.url,
    required this.title,
    required this.isCurrent,
  });

  /// Position in the history, oldest first.
  final int index;
  final Uri url;
  final String title;
  final bool isCurrent;

  @override
  bool operator ==(Object other) =>
      other is HistoryEntry &&
      other.index == index &&
      other.url == url &&
      other.title == title &&
      other.isCurrent == isCurrent;

  @override
  int get hashCode => Object.hash(index, url, title, isCurrent);
}

/// Network blocking rules for the web views, in WebKit's rule shape
/// (`trigger` and `action`). Each platform's compiler decides what goes in.
@immutable
class ContentRules {
  const ContentRules(this.entries);

  /// No blocking.
  static const ContentRules none = ContentRules(<Map<String, Object?>>[]);

  final List<Map<String, Object?>> entries;

  bool get isEmpty => entries.isEmpty;
}

/// What can differ for one site in a web view.
@immutable
class SiteBehavior {
  const SiteBehavior({this.javaScript = true, this.desktop = false});

  /// False turns JavaScript off for the site.
  final bool javaScript;

  /// True asks for the desktop version of the site.
  final bool desktop;

  @override
  bool operator ==(Object other) =>
      other is SiteBehavior &&
      other.javaScript == javaScript &&
      other.desktop == desktop;

  @override
  int get hashCode => Object.hash(javaScript, desktop);
}

/// How a site is to be treated, asked for an address before it loads.
/// Must be fast and must not throw.
typedef SiteBehaviorResolver = SiteBehavior Function(Uri url);

/// JavaScript to run in a page as it starts and again when it has loaded,
/// chosen by the page's address. Null or empty means nothing to run. Must be
/// fast and must not throw.
typedef PageScriptProvider = String? Function(Uri pageUrl);

/// Receives the events of one tab.
typedef TabEventSink = void Function(TabEvent event);

/// The web engine behind every tab. Screens and providers talk to this
/// contract only; the plugin lives in `platform/`.
///
/// The engine owns the live controllers, keyed by tab id. Later batches add
/// state saving, content rules, dialogs, find, print, long-press and the
/// back/forward list.
abstract interface class BrowserEngine {
  /// Erases what the sites in [hosts] stored, after private tabs have closed.
  Future<void> clearIncognitoData(Set<String> hosts);

  /// Sets the policy asked before every navigation.
  void setNavigationPolicy(NavigationPolicy policy);

  /// Makes the web view forget what it remembers about refused certificates.
  /// Android keeps a refusal for the same host, so without this a reload
  /// after the person chose to continue would be refused again without the
  /// app being asked. A tab with no live view, or a platform that keeps
  /// nothing, does nothing.
  Future<void> forgetCertificateDecisions(String tabId);

  /// Sets who answers dialogs, permissions, new windows, certificate errors
  /// and renderer loss. With none, the engine refuses all of them: dialogs
  /// are dismissed, permissions denied, windows blocked.
  void setHost(EngineHost? host);

  /// The widget that shows the tab. Events go to [sink].
  Widget buildTab(TabViewConfig config, TabEventSink sink);

  Future<void> load(String tabId, Uri uri);
  Future<void> goBack(String tabId);
  Future<void> goForward(String tabId);
  Future<void> reload(String tabId);
  Future<void> stop(String tabId);

  /// Highlights every match of [query] in the page and reports the count as
  /// [FindResult] events. An empty query clears the highlights.
  Future<void> findAll(String tabId, String query);

  /// Moves the highlight to the next or the previous match.
  Future<void> findNext(String tabId, {required bool forward});

  /// Removes the find highlights.
  Future<void> clearMatches(String tabId);

  /// Opens the system's print dialog for the page (which can save as PDF).
  Future<void> printPage(String tabId);

  /// The tab's session history, oldest first. Empty when there is no live
  /// view.
  Future<List<HistoryEntry>> backForwardList(String tabId);

  /// Jumps to the history entry at [index] of [backForwardList].
  Future<void> goToIndex(String tabId, int index);

  /// Releases the web view of a tab.
  Future<void> dispose(String tabId);

  /// True while a tab has a live web view.
  bool isLive(String tabId);

  /// The tab's whole navigation state, or null when it has no live view or
  /// the platform could not produce it.
  Future<Uint8List?> saveState(String tabId);

  /// Runs JavaScript in the tab's page and returns what it evaluated to, or
  /// null when there is no live view or the script failed.
  Future<Object?> evaluate(String tabId, String script);

  /// A small PNG of what the tab shows, or null when that is not possible.
  Future<Uint8List?> takeThumbnail(String tabId);

  /// Whether this engine hands network blocking rules to the web views. When
  /// it does not, there is no point compiling them.
  bool get appliesContentRules;

  /// Sets the network blocking rules. Views built afterwards start with them
  /// and live views are switched over; a page already showing keeps what it
  /// loaded until it is reloaded.
  Future<void> setContentRules(ContentRules rules);

  /// Sets what runs in each page as it starts and loads (element hiding).
  void setPageScripts(PageScriptProvider? provider);

  /// Sets how each site is treated. The engine applies the answer for an
  /// address before the address loads, in every tab.
  void setSiteBehaviorResolver(SiteBehaviorResolver? resolver);

  /// Asks again how the address showing in [tabId] is to be treated, and
  /// reloads the page if the answer changed.
  Future<void> refreshSiteBehavior(String tabId);
}
