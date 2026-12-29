import 'package:flutter/widgets.dart';

import 'contracts/app_info.dart';
import 'contracts/external_launcher.dart';
import 'contracts/pdf_viewer.dart';
import 'contracts/permissions.dart';
import 'contracts/share.dart';
import 'error/global_error_handler.dart';
import 'blocklist/blocklist_service.dart';
import 'providers/incognito_provider.dart';
import 'providers/suggestion_provider.dart';
import 'providers/bookmarks_provider.dart';
import 'providers/history_provider.dart';
import 'providers/adblock_provider.dart';
import 'providers/feature_flags_provider.dart';
import 'providers/feedback_provider.dart';
import 'providers/locale_provider.dart';
import 'providers/settings_provider.dart';
import 'providers/site_settings_provider.dart';
import 'providers/tabs_provider.dart';
import 'providers/theme_provider.dart';
import 'services/engine_host_service.dart';
import 'services/pdf_fetch_service.dart';
import 'contracts/browser_engine.dart';
import 'contracts/default_browser.dart';
import 'providers/downloads_provider.dart';
import 'providers/find_provider.dart';
import 'services/download_service.dart';
import 'services/incoming_link_service.dart';
import 'services/session_restore_service.dart';
import 'services/url_policy_service.dart';
import 'services/tab_lifecycle_service.dart';
import 'services/thumbnail_cache.dart';
import 'storage/persistence_guard.dart';

/// Everything the screens need, built once at start-up. It holds contracts
/// and providers only; the platform code that implements them is never
/// visible here.
class AppDependencies {
  const AppDependencies({
    required this.settings,
    required this.theme,
    required this.locale,
    required this.tabs,
    required this.errorHandler,
    required this.launcher,
    required this.share,
    required this.appInfo,
    required this.sessionRestore,
    required this.tabLifecycle,
    required this.persistenceGuard,
    required this.thumbnails,
    required this.feedback,
    required this.blocklist,
    required this.siteSettings,
    required this.featureFlags,
    required this.adblock,
    required this.urlPolicy,
    required this.engineHost,
    required this.engine,
    required this.find,
    required this.incognito,
    required this.suggestions,
    required this.history,
    required this.bookmarks,
    required this.downloads,
    required this.downloadService,
    required this.incomingLinks,
    required this.defaultBrowser,
    required this.permissions,
    required this.pdfRenderer,
    required this.pdfFetch,
  });

  final SettingsProvider settings;
  final ThemeProvider theme;
  final LocaleProvider locale;
  final TabsProvider tabs;
  final GlobalErrorHandler errorHandler;
  final ExternalLauncher launcher;
  final Share share;
  final AppInfo appInfo;
  final SessionRestoreService sessionRestore;
  final TabLifecycleService tabLifecycle;
  final PersistenceGuard persistenceGuard;
  final ThumbnailCache thumbnails;
  final FeedbackProvider feedback;
  final BlocklistService blocklist;
  final SiteSettingsProvider siteSettings;
  final UrlPolicyService urlPolicy;
  final FeatureFlagsProvider featureFlags;
  final AdblockProvider adblock;

  /// Answers the web view's dialogs, permissions, windows and warnings.
  final EngineHostService engineHost;

  /// The web engine, for the few actions screens ask of it directly.
  final BrowserEngine engine;

  /// Find in page.
  final FindProvider find;
  final IncognitoProvider incognito;
  final SuggestionProvider suggestions;

  final HistoryProvider history;
  final BookmarksProvider bookmarks;

  /// The downloads, listed and stored.
  final DownloadsProvider downloads;

  /// Starts, pauses, resumes, cancels and retries downloads.
  final DownloadService downloadService;

  /// Opens the links other apps send to this one.
  final IncomingLinkService incomingLinks;

  /// Making this app the default browser.
  final DefaultBrowser defaultBrowser;
  final Permissions permissions;
  final PdfRenderer pdfRenderer;
  final PdfFetchService pdfFetch;

  /// Stops the background work. Called when the app goes away.
  void dispose() {
    find.dispose();
    incognito.dispose();
    suggestions.dispose();
    downloadService.dispose();
    history.dispose();
    bookmarks.dispose();
    downloads.dispose();
    incomingLinks.dispose();
    sessionRestore.dispose();
    tabLifecycle.dispose();
    feedback.dispose();
    adblock.dispose();
    featureFlags.dispose();
    siteSettings.dispose();
    blocklist.dispose();
  }
}

/// Makes [AppDependencies] available to every screen below it.
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.dependencies, required super.child});

  final AppDependencies dependencies;

  /// The dependencies above [context]. Throws when there are none.
  static AppDependencies of(BuildContext context) {
    final AppScope? scope = context
        .dependOnInheritedWidgetOfExactType<AppScope>();
    if (scope == null) {
      throw FlutterError(
        'AppScope.of() was called with a context that has no AppScope above it.',
      );
    }
    return scope.dependencies;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      dependencies != oldWidget.dependencies;
}
