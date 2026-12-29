import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/app_scope.dart';
import '../core/models/bookmark.dart';
import '../core/services/suggestion_service.dart';
import '../core/models/download_item.dart';
import '../core/constants/design_tokens.dart';
import '../core/constants/route_names.dart';
import '../core/constants/spacing.dart';
import '../core/contracts/browser_engine.dart';
import '../core/contracts/engine_host.dart';
import '../core/models/js_dialog.dart';
import '../core/models/site_setting.dart';
import '../core/models/tab_model.dart';
import '../core/providers/site_settings_provider.dart';
import '../core/providers/tabs_provider.dart';
import '../core/services/engine_host_service.dart';
import '../core/theme/theme_builder.dart';
import '../l10n/l10n_extensions.dart';
import 'incognito_home.dart';
import '../widgets/browser/address_bar.dart';
import '../widgets/browser/back_forward_sheet.dart';
import '../widgets/browser/bookmark_edit_sheet.dart';
import '../widgets/browser/browser_menu_sheet.dart';
import '../widgets/browser/suggestion_list.dart';
import '../widgets/browser/download_sheet.dart';
import '../widgets/browser/browser_nav_bar.dart';
import '../widgets/browser/find_bar.dart';
import '../widgets/browser/image_long_press_menu.dart';
import '../widgets/browser/js_alert_dialog.dart' as js_dialog;
import '../widgets/browser/new_tab_page.dart';
import '../widgets/browser/page_progress_bar.dart';
import '../widgets/browser/shield_button.dart';
import '../widgets/browser/https_interstitial.dart';
import '../widgets/browser/open_in_system_browser_banner.dart';
import '../widgets/browser/site_settings_sheet.dart';
import '../widgets/browser/tab_count_button.dart';
import '../widgets/browser/view_mode_toggle.dart';
import '../widgets/core/app_scaffold.dart';
import '../widgets/core/clipboard_action.dart';
import '../widgets/core/error_state.dart';
import '../widgets/core/persistence_warning_banner.dart';
import '../widgets/icons/semantic_icons.dart';

/// The browser: the address bar and progress bar on top, the page in the
/// middle, the navigation bar below. Chrome is fixed; only the page moves.
class BrowserScreen extends StatefulWidget {
  const BrowserScreen({super.key});

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen>
    implements HostPresenter {
  /// The address bar's focus, so the start page's search field can open it.
  final FocusNode _addressFocus = FocusNode(debugLabel: 'address-bar');

  @override
  void initState() {
    super.initState();
    _addressFocus.addListener(_onAddressFocus);
  }

  AppDependencies? _deps;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The web view asks the person through this screen while it shows.
    final AppDependencies deps = AppScope.of(context);
    if (!identical(deps, _deps)) {
      _deps?.engineHost.detachPresenter(this);
      _deps = deps;
      deps.engineHost.attachPresenter(this);
    }
  }

  void _onAddressFocus() {
    if (!_addressFocus.hasFocus) {
      _deps?.suggestions.clear();
    }
  }

  @override
  void dispose() {
    final AppDependencies? deps = _deps;
    if (deps != null) {
      deps.engineHost.detachPresenter(this);
      unawaited(deps.engineHost.releaseFullscreen());
    }
    _addressFocus
      ..removeListener(_onAddressFocus)
      ..dispose();
    super.dispose();
  }

  @override
  Future<JsDialogResult?> showJsDialog({
    required JsDialogKind kind,
    required String host,
    required String message,
    required String? defaultValue,
    required bool offerPrevent,
  }) async {
    if (!mounted) {
      return null;
    }
    return js_dialog.showJsDialog(
      context: context,
      kind: kind,
      host: host,
      message: message,
      defaultValue: defaultValue,
      offerPrevent: offerPrevent,
    );
  }

  @override
  Future<PermissionDecision?> askPermission({
    required String host,
    required SitePermissionKind kind,
  }) async {
    if (!mounted) {
      return null;
    }
    return showPermissionPrompt(context: context, host: host, kind: kind);
  }

  @override
  void showPdf(Uri url) {
    if (mounted) {
      unawaited(
        Navigator.of(context).pushNamed<void>(RouteNames.pdf, arguments: url),
      );
    }
  }

  @override
  void showDownloadNotice(DownloadNotice notice, {String? fileName}) {
    final AppDependencies? deps = _deps;
    if (!mounted || deps == null) {
      return;
    }
    final l10n = context.l10n;
    final String name = fileName ?? l10n.downloadThisFile;
    switch (notice) {
      case DownloadNotice.started:
        deps.feedback.show(l10n.downloadStarted(name));
      case DownloadNotice.saved:
        deps.feedback.show(l10n.downloadSaved(name));
      case DownloadNotice.notSupported:
        deps.feedback.show(l10n.downloadNotSupported, isError: true);
      case DownloadNotice.tooLarge:
        deps.feedback.show(l10n.downloadTooLarge(name), isError: true);
      case DownloadNotice.resendFailed:
        deps.feedback.show(l10n.downloadResendFailed, isError: true);
      case DownloadNotice.failed:
        deps.feedback.show(l10n.downloadFailed(name), isError: true);
    }
  }

  @override
  Future<bool> askDownload(DownloadPrompt prompt) async {
    if (!mounted) {
      return false;
    }
    return showDownloadConfirm(context: context, prompt: prompt);
  }

  @override
  void showDownloadProgress(String id) {
    final AppDependencies? deps = _deps;
    if (!mounted || deps == null) {
      return;
    }
    unawaited(showDownloadProgressSheet(context: context, deps: deps, id: id));
  }

  @override
  Future<bool> askResendForm({required String host, String? fileName}) async {
    if (!mounted) {
      return false;
    }
    final JsDialogResult answer = await js_dialog.showJsDialog(
      context: context,
      kind: JsDialogKind.confirm,
      host: host,
      message: context.l10n.downloadResendMessage(
        fileName ?? context.l10n.downloadThisFile,
      ),
      defaultValue: null,
      offerPrevent: false,
    );
    return answer.accepted;
  }

  @override
  void showPressMenu(LongPressTarget target) {
    final AppDependencies? deps = _deps;
    // Not over another sheet or dialog.
    if (!mounted ||
        deps == null ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    unawaited(
      showLongPressMenu(
        context: context,
        linkUrl: target.link?.toString(),
        imageUrl: target.image?.toString(),
        onOpen: (String url) => deps.tabs.navigate(url),
        onOpenInNewTab: (String url) => _openInNewTab(deps, url),
        onOpenInPrivateTab: (String url) =>
            deps.tabs.openTab(url: Uri.tryParse(url), isIncognito: true),
        onCopyLink: (String url) => unawaited(_copyLink(deps, url)),
        onShare: (String url) {
          final Uri? uri = Uri.tryParse(url);
          if (uri != null) {
            unawaited(deps.share.shareUrl(uri));
          }
        },
        onSaveImage: (String url) {
          final Uri? uri = Uri.tryParse(url);
          if (uri != null) {
            unawaited(
              deps.engineHost.downloadRequested(
                target.tabId,
                DownloadOffer(url: uri, navigation: false),
              ),
            );
          }
        },
      ),
    );
  }

  /// Opens a link beside the showing tab; from a private tab it stays private.
  void _openInNewTab(AppDependencies deps, String url) {
    final String? opened = deps.tabs.openTab(
      url: Uri.tryParse(url),
      isIncognito: deps.tabs.activeTab.isIncognito,
    );
    if (opened == null && mounted) {
      deps.feedback.show(context.l10n.feedbackTabLimit, isError: true);
    }
  }

  Future<void> _showHistory(AppDependencies deps) async {
    final String tabId = deps.tabs.activeTab.id;
    final List<HistoryEntry> entries = await deps.engine.backForwardList(tabId);
    if (!mounted || entries.isEmpty || deps.tabs.activeTab.id != tabId) {
      return;
    }
    await showBackForwardSheet(
      context: context,
      entries: entries,
      onSelected: (int index) => unawaited(deps.engine.goToIndex(tabId, index)),
    );
  }

  @override
  void pageRecovered() {
    if (mounted) {
      _deps?.feedback.show(context.l10n.feedbackPageRecovered);
    }
  }

  /// Opens the tab list with a fresh preview of the page showing.
  Future<void> _openTabs(AppDependencies deps) async {
    await deps.tabLifecycle.captureActiveThumbnail();
    if (!mounted) {
      return;
    }
    await Navigator.of(context).pushNamed<void>(RouteNames.tabs);
  }

  List<MenuAction> _menuActions(
    BuildContext context,
    AppDependencies deps,
    TabModel tab,
    TabRuntime runtime,
  ) {
    final l10n = context.l10n;
    final bool hasPage = !tab.isBlank;
    return <MenuAction>[
      if (hasPage)
        MenuAction(
          id: runtime.isLoading ? 'stop' : 'reload',
          label: runtime.isLoading ? l10n.menuStop : l10n.menuReload,
          glyph: runtime.isLoading ? AppIcons.close : AppIcons.reload,
          group: MenuGroup.quick,
          onSelected: runtime.isLoading ? deps.tabs.stop : deps.tabs.reload,
        ),
      if (hasPage)
        MenuAction(
          id: 'share',
          label: l10n.menuShare,
          glyph: AppIcons.share,
          group: MenuGroup.quick,
          onSelected: () {
            final Uri? uri = Uri.tryParse(tab.url);
            if (uri != null) {
              unawaited(deps.share.shareUrl(uri, title: tab.title));
            }
          },
        ),
      if (hasPage)
        MenuAction(
          id: 'bookmark',
          label: deps.bookmarks.isBookmarked(tab.url)
              ? l10n.menuBookmarked
              : l10n.menuBookmark,
          glyph: AppIcons.bookmark,
          group: MenuGroup.quick,
          onSelected: () {
            final Bookmark? saved = deps.bookmarks.byUrl(tab.url);
            if (saved != null) {
              unawaited(
                showBookmarkEditSheet(
                  context: context,
                  deps: deps,
                  bookmark: saved,
                ),
              );
              return;
            }
            unawaited(
              deps.bookmarks.add(
                tab.url,
                title: tab.title ?? '',
                faviconUrl: tab.faviconUrl,
              ),
            );
            deps.feedback.show(l10n.bookmarkAdded);
          },
        ),
      if (hasPage)
        MenuAction(
          id: 'find',
          label: l10n.menuFind,
          glyph: AppIcons.search,
          group: MenuGroup.quick,
          onSelected: deps.find.open,
        ),
      if (hasPage)
        MenuAction(
          id: 'copy-link',
          label: l10n.menuCopyLink,
          glyph: AppIcons.copy,
          group: MenuGroup.page,
          onSelected: () => unawaited(_copyLink(deps, tab.url)),
        ),
      // A site setting is stored, so private tabs do not offer them.
      if (SiteSettingsProvider.hostOf(tab.url) case final String host
          when !tab.isIncognito)
        MenuAction(
          id: 'site-settings',
          label: l10n.menuSiteSettings,
          glyph: AppIcons.shieldCheck,
          group: MenuGroup.page,
          onSelected: () => unawaited(
            showSiteSettingsSheet(context: context, deps: deps, host: host),
          ),
        ),
      if (hasPage)
        MenuAction(
          id: 'open-external',
          label: l10n.menuOpenInBrowser,
          glyph: AppIcons.openExternal,
          group: MenuGroup.more,
          onSelected: () {
            final Uri? uri = Uri.tryParse(tab.url);
            if (uri != null) {
              unawaited(deps.launcher.openInSystemBrowser(uri));
            }
          },
        ),
      if (hasPage)
        MenuAction(
          id: 'print',
          label: l10n.menuPrint,
          glyph: AppIcons.print,
          group: MenuGroup.more,
          onSelected: () => unawaited(deps.engine.printPage(tab.id)),
        ),
      if (hasPage &&
          !tab.isIncognito &&
          SiteSettingsProvider.hostOf(tab.url) != null)
        _desktopSiteAction(deps, SiteSettingsProvider.hostOf(tab.url)!),
      MenuAction(
        id: 'new-tab',
        label: l10n.menuNewTab,
        glyph: AppIcons.add,
        group: MenuGroup.tabs,
        onSelected: deps.tabs.openTab,
      ),
      MenuAction(
        id: 'new-private-tab',
        label: l10n.menuNewPrivateTab,
        glyph: AppIcons.lock,
        group: MenuGroup.tabs,
        onSelected: () => deps.tabs.openTab(isIncognito: true),
      ),
      if (deps.tabs.canReopenClosed)
        MenuAction(
          id: 'reopen-tab',
          label: l10n.menuReopenTab,
          glyph: AppIcons.history,
          group: MenuGroup.tabs,
          onSelected: deps.tabs.reopenClosedTab,
        ),
      MenuAction(
        id: 'bookmarks',
        label: l10n.bookmarksTitle,
        glyph: AppIcons.folder,
        group: MenuGroup.library,
        onSelected: () => unawaited(
          Navigator.of(context).pushNamed<void>(RouteNames.bookmarks),
        ),
      ),
      MenuAction(
        id: 'history',
        label: l10n.historyTitle,
        glyph: AppIcons.history,
        group: MenuGroup.library,
        onSelected: () => unawaited(
          Navigator.of(context).pushNamed<void>(RouteNames.history),
        ),
      ),
      MenuAction(
        id: 'downloads',
        label: l10n.menuDownloads,
        glyph: AppIcons.download,
        group: MenuGroup.library,
        onSelected: () => unawaited(
          Navigator.of(context).pushNamed<void>(RouteNames.downloads),
        ),
      ),
      MenuAction(
        id: 'settings',
        label: l10n.menuSettings,
        glyph: AppIcons.settings,
        group: MenuGroup.app,
        onSelected: () => unawaited(
          Navigator.of(context).pushNamed<void>(RouteNames.settings),
        ),
      ),
    ];
  }

  /// The mobile or desktop version of the showing site. The switch reads the
  /// stored choice itself, so it follows a tap while the menu stays open.
  MenuAction _desktopSiteAction(AppDependencies deps, String host) {
    final l10n = context.l10n;
    bool desktop() => deps.siteSettings.forHost(host).desktopMode ?? false;
    Future<void> set(bool on) => deps.siteSettings.update(
      host,
      (SiteSetting s) => s.copyWith(desktopMode: on),
    );
    return MenuAction(
      id: 'desktop-site',
      label: l10n.siteDesktop,
      glyph: desktop() ? AppIcons.desktop : AppIcons.mobile,
      group: MenuGroup.page,
      closesMenu: false,
      onSelected: () => unawaited(set(!desktop())),
      trailing: ListenableBuilder(
        listenable: deps.siteSettings,
        builder: (BuildContext context, Widget? _) =>
            ViewModeToggle(desktop: desktop(), onChanged: set),
      ),
    );
  }

  /// The ad-blocking shield, only while a web page is showing.
  Widget? _shield(AppDependencies deps, TabModel tab) {
    final String? host = SiteSettingsProvider.hostOf(tab.url);
    if (host == null || tab.isIncognito) {
      return null;
    }
    return ListenableBuilder(
      listenable: deps.adblock,
      builder: (BuildContext context, Widget? _) => ShieldButton(
        state: !deps.adblock.enabled
            ? ShieldState.off
            : deps.siteSettings.forHost(host).adblockEnabled
            ? ShieldState.on
            : ShieldState.siteOff,
        onTap: () => unawaited(
          showSiteSettingsSheet(context: context, deps: deps, host: host),
        ),
      ),
    );
  }

  Future<void> _copyLink(AppDependencies deps, String url) async {
    // Read before the await: the context may not be usable afterwards.
    final l10n = context.l10n;
    final bool copied = await copyToClipboard(url);
    deps.feedback.show(
      copied ? l10n.feedbackLinkCopied : l10n.feedbackCopyFailed,
      isError: !copied,
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppDependencies deps = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        deps.tabs,
        deps.find,
        deps.suggestions,
        _addressFocus,
      ]),
      builder: (BuildContext context, Widget? _) {
        final TabsState state = deps.tabs.value;
        final bool finding = deps.find.value.isOpen;
        final TabModel tab = state.activeTab;
        final TabRuntime runtime = state.activeRuntime;
        return PopScope(
          // With history, Back goes back in the page; at the start of the
          // history it leaves the app.
          canPop: !runtime.canGoBack && !finding && !_addressFocus.hasFocus,
          onPopInvokedWithResult: (bool didPop, Object? result) {
            if (didPop) {
              return;
            }
            // Back leaves the address bar, or closes the find bar, before it
            // moves the page.
            if (_addressFocus.hasFocus) {
              _addressFocus.unfocus();
            } else if (finding) {
              deps.find.close();
            } else {
              deps.tabs.goBack();
            }
          },
          child: AppScaffold(
            top: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: AppInsets.symmetric(
                    horizontal: Spacing.m,
                    vertical: Spacing.s,
                  ),
                  child: AddressBar(
                    focusNode: _addressFocus,
                    trailing: _shield(deps, tab),
                    url: tab.url,
                    onTyped: deps.suggestions.query,
                    complete: deps.suggestions.complete,
                    onSubmitted: (String text) {
                      deps.suggestions.clear();
                      deps.tabs.navigate(text);
                    },
                  ),
                ),
                if (tab.isIncognito) const _PrivateStrip(),
                PageProgressBar(
                  progress: runtime.progress,
                  isLoading: runtime.isLoading,
                ),
                PersistenceWarningBanner(guard: deps.persistenceGuard),
                if (state.suggestionOf(tab.id) case final UseSystemBrowser s)
                  OpenInSystemBrowserBanner(
                    host: s.uri.host,
                    onOpen: () {
                      unawaited(deps.launcher.openInSystemBrowser(s.uri));
                      deps.tabs.dismissSuggestion(tab.id);
                    },
                    onDismiss: () => deps.tabs.dismissSuggestion(tab.id),
                  ),
              ],
            ),
            body: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: _PageArea(
                    state: state,
                    tab: tab,
                    runtime: runtime,
                    deps: deps,
                  ),
                ),
                if (_addressFocus.hasFocus && deps.suggestions.value.isNotEmpty)
                  Positioned.fill(
                    child: SuggestionList(
                      items: deps.suggestions.value,
                      onPick: (Suggestion s) {
                        _addressFocus.unfocus();
                        deps.suggestions.clear();
                        final String? open = s.tabId;
                        if (open != null) {
                          deps.tabs.selectTab(open);
                        } else {
                          deps.tabs.navigate(s.url);
                        }
                      },
                    ),
                  ),
              ],
            ),
            bottomBehavior: finding
                ? BottomChromeBehavior.stayAboveKeyboard
                : BottomChromeBehavior.hideWithKeyboard,
            bottom: finding
                ? FindBar(find: deps.find)
                : BrowserNavBar(
                    tabsButton: TabCountButton(
                      count: state.tabs.length,
                      onTap: () => unawaited(_openTabs(deps)),
                    ),
                    canGoBack: runtime.canGoBack,
                    canGoForward: runtime.canGoForward,
                    isLoading: runtime.isLoading,
                    onBack: deps.tabs.goBack,
                    onForward: deps.tabs.goForward,
                    onReload: deps.tabs.reload,
                    onStop: deps.tabs.stop,
                    onShowHistory: () => unawaited(_showHistory(deps)),
                    onMenu: () => unawaited(
                      showBrowserMenu(
                        context: context,
                        actions: _menuActions(context, deps, tab, runtime),
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

/// Says that the tab showing is private.
class _PrivateStrip extends StatelessWidget {
  const _PrivateStrip();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: incognitoAccent,
      child: Padding(
        padding: AppInsets.symmetric(vertical: Spacing.xs),
        child: Text(
          context.l10n.privateTab,
          textAlign: TextAlign.center,
          style: AppTheme.of(context).text.caption
              .copyWith(color: const Color(0xFFFFFFFF)),
        ),
      ),
    );
  }
}

class _PageArea extends StatelessWidget {
  const _PageArea({
    required this.state,
    required this.tab,
    required this.runtime,
    required this.deps,
  });

  final TabsState state;
  final TabModel tab;
  final TabRuntime runtime;
  final AppDependencies deps;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    // Every live tab keeps its view mounted, so switching tabs keeps each
    // page's history and scroll. Hibernated tabs have no view at all; the
    // showing one is woken by the lifecycle service, which restores its state
    // before the view is built. Until then the page area is plain.
    return Stack(
      children: <Widget>[
        Positioned.fill(child: ColoredBox(color: theme.palette.bgPrimary)),
        for (final TabModel t in state.tabs)
          // A window a page opened has no address yet but already has a view.
          if (state.isLive(t.id) && (!t.isBlank || deps.tabs.isWindowTab(t.id)))
            Positioned.fill(
              // A new generation mounts a new view, for a tab whose renderer
              // was lost.
              key: ValueKey<String>(
                'page-${t.id}-${deps.tabs.generationOf(t.id)}',
              ),
              child: Offstage(
                offstage: t.id != tab.id,
                child: TickerMode(
                  enabled: t.id == tab.id,
                  child: deps.tabs.buildView(t),
                ),
              ),
            ),
        if (tab.isBlank && !deps.tabs.isWindowTab(tab.id))
          Positioned.fill(
            child: tab.isIncognito
                ? IncognitoHome(
                    sharesCookies:
                        defaultTargetPlatform == TargetPlatform.android,
                  )
                : NewTabPage(),
          ),
        if (state.suggestionOf(tab.id) case final HttpsUnavailable s)
          Positioned.fill(
            child: HttpsInterstitial(
              kind: InterstitialKind.httpsUnavailable,
              host: s.httpUri.host,
              onGoBack: () {
                deps.tabs.dismissSuggestion(tab.id);
                if (runtime.canGoBack) {
                  deps.tabs.goBack();
                }
              },
              onContinue: () {
                deps.urlPolicy.allowHttp(s.httpUri.host);
                deps.tabs.dismissSuggestion(tab.id);
                deps.tabs.navigate(s.httpUri.toString());
              },
            ),
          )
        else if (state.suggestionOf(tab.id) case final CertificateProblem c)
          Positioned.fill(
            child: HttpsInterstitial(
              kind: InterstitialKind.certificate,
              host: c.url.host,
              detail: c.detail,
              onGoBack: () {
                deps.tabs.dismissSuggestion(tab.id);
                if (runtime.canGoBack) {
                  deps.tabs.goBack();
                }
              },
              onContinue: () => unawaited(
                deps.engineHost.continueDespiteCertificate(tab.id, c.url.host),
              ),
            ),
          )
        else if (runtime.error != null)
          Positioned.fill(
            child: ColoredBox(
              color: theme.palette.bgPrimary,
              child: ErrorState(
                error: runtime.error!,
                onRetry: deps.tabs.reload,
              ),
            ),
          ),
      ],
    );
  }
}
