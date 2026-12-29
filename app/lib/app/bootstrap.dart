import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../core/services/incognito_cleanup_service.dart';
import '../core/providers/incognito_provider.dart';
import '../core/services/history_service.dart';
import '../core/services/bookmark_service.dart';
import '../core/providers/suggestion_provider.dart';
import '../core/providers/history_provider.dart';
import '../core/providers/bookmarks_provider.dart';
import '../core/app_scope.dart';
import '../core/blocklist/blocklist_service.dart';
import '../core/blocklist/blocklist_verifier.dart';
import '../core/constants/app_constants.dart';
import '../core/error/error_taxonomy.dart';
import '../core/models/app_settings.dart';
import '../core/error/global_error_handler.dart';
import '../core/providers/downloads_provider.dart';
import '../core/providers/find_provider.dart';
import '../core/providers/adblock_provider.dart';
import '../core/providers/feature_flags_provider.dart';
import '../core/providers/feedback_provider.dart';
import '../core/providers/locale_provider.dart';
import '../core/providers/settings_provider.dart';
import '../core/providers/site_settings_provider.dart';
import '../core/providers/tabs_provider.dart';
import '../core/providers/theme_provider.dart';
import '../core/services/adblock_engine_binding.dart';
import '../core/services/engine_host_service.dart';
import '../core/services/pdf_fetch_service.dart';
import '../core/services/site_behavior_binding.dart';
import '../core/services/download_service.dart';
import '../core/services/incoming_link_service.dart';
import '../core/services/session_restore_service.dart';
import '../core/services/settings_service.dart';
import '../core/services/site_settings_service.dart';
import '../core/services/tab_lifecycle_service.dart';
import '../core/services/thumbnail_cache.dart';
import '../core/services/url_policy_service.dart';
import '../core/storage/migrations.dart';
import '../core/storage/persistence_guard.dart';
import '../core/storage/webview_state_store.dart';
import '../core/utils/background.dart';
import '../platform/platform_factory.dart';
import '../platform/platform_info.dart';

/// Builds everything the app needs before the first frame. Tests pass their
/// own [platform] services.
Future<AppDependencies> bootstrap({
  required GlobalErrorHandler errorHandler,
  PlatformServices? platform,
  Future<Uint8List> Function(String assetPath)? loadAssetBytes,
  BackgroundRunner backgroundRunner = runHere,
}) async {
  // Dates are formatted with intl; the basic localization layer does not load
  // its date data, so it is loaded here, once.
  await initializeDateFormatting();
  final Future<Uint8List> Function(String) assets =
      loadAssetBytes ??
      (String path) async => (await rootBundle.load(path)).buffer.asUint8List();
  final PlatformServices services =
      platform ?? await createPlatformServices(PlatformInfo.current());

  final PersistenceGuard guard = PersistenceGuard(
    onError: (AppError error) => errorHandler.report(error),
  );
  await guard.run<void>('settings', () async {
    await KeyValueMigrations.app.run(services.keyValueStore);
  }, fallback: () {});

  final SettingsProvider settings = SettingsProvider(
    service: SettingsService(services.keyValueStore),
  );
  await settings.load();

  final UrlPolicyService urlPolicy = UrlPolicyService(
    httpsOnly: () => settings.value.httpsOnly,
  );
  final TabsProvider tabs = TabsProvider(
    engine: services.engine,
    searchEngine: () => AppConstants.engineById(settings.value.searchEngineId),
    takePendingUpgrade: urlPolicy.takePendingUpgrade,
    needsSystemBrowser: UrlPolicyService.needsSystemBrowser,
    isEmbeddedBlock: UrlPolicyService.isEmbeddedBlock,
  );
  services.engine.setNavigationPolicy(urlPolicy.decide);

  final ThumbnailCache thumbnails = ThumbnailCache(services.fileStore);
  // The database is opened here, by the first feature that needs it. If it
  // cannot be opened the guard records it and site settings stay in memory.
  await guard.run<void>(
    'database',
    () => services.localDatabase.open(DatabaseMigrations.app.toSchema()),
    fallback: () {},
  );
  final SiteSettingsService siteService = SiteSettingsService(
    services.localDatabase,
    guard,
  );
  await siteService.load();
  final SiteSettingsProvider siteSettings = SiteSettingsProvider(
    service: siteService,
    tabs: tabs,
  );
  // Listens to the site settings for the life of the app.
  SiteBehaviorBinding(
    engine: services.engine,
    siteSettings: siteSettings,
    tabs: tabs,
  );

  final Uint8List publicKey = base64Decode(
    utf8.decode(await assets('assets/blocklist/update_public_key.txt')).trim(),
  );
  final BlocklistService blocklist = BlocklistService(
    http: services.httpClient,
    files: services.fileStore,
    verifier: BlocklistVerifier(publicKey),
    loadAssetBytes: assets,
    appVersion: services.appInfo.version,
    runner: backgroundRunner,
  );
  final FeatureFlagsProvider featureFlags = FeatureFlagsProvider(blocklist);
  final AdblockProvider adblock = AdblockProvider(
    blocklist: blocklist,
    settings: settings,
    sites: siteSettings,
    flags: featureFlags,
    store: services.keyValueStore,
    runner: backgroundRunner,
  );
  final PlatformInfo platformInfo = PlatformInfo.current();
  // Listens to the settings for the life of the app; nothing needs to hold it.
  AdblockEngineBinding(
    engine: services.engine,
    adblock: adblock,
    tabs: tabs,
    target: platformInfo.isIOS ? RuleTarget.ios : RuleTarget.android,
  );
  // The blocklist loads in the background so the first screen is not delayed;
  // the weekly check follows when the person has turned it on.
  unawaited(blocklist.initialize().then((_) => adblock.autoRefreshIfDue()));

  final TabLifecycleService lifecycle = TabLifecycleService(
    tabs: tabs,
    engine: services.engine,
    states: WebViewStateStore(services.fileStore),
    thumbnails: thumbnails,
    guard: guard,
  );
  final EngineHostService engineHost = EngineHostService(
    engine: services.engine,
    tabs: tabs,
    sites: siteSettings,
    permissions: services.permissions,
    fullscreen: services.fullscreen,
    lifecycle: lifecycle,
  );
  services.engine.setHost(engineHost);
  // Downloads: the list from the database, the engine that carries them out,
  // and the service that sends each one down the right path. The engine host
  // hands it what the web views report and what the person is asked.
  final DownloadsProvider downloads = DownloadsProvider(
    services.localDatabase,
    guard,
  );
  await downloads.load();
  await services.downloadEngine.initialize();
  final DownloadService downloadService = DownloadService(
    engine: services.downloadEngine,
    cookies: services.cookieStore,
    http: services.httpClient,
    files: services.fileStore,
    downloads: downloads,
    isIos: PlatformInfo.current().isIOS,
    requestBlob: engineHost.requestBlobFromPage,
    confirmResend: engineHost.confirmResend,
    confirm: engineHost.confirmDownload,
    requestResend: engineHost.resendFormFromPage,
    ensureNotifications: services.permissions.requestNotifications,
  )..start();
  engineHost.attachDownloads(downloadService, downloads);
  final HistoryService historyService = HistoryService(
    services.localDatabase,
    guard,
    enabled: () => settings.value.historyEnabled,
  );
  await historyService.load();
  final HistoryProvider history = HistoryProvider(historyService);
  tabs.onVisit = (Uri url, String? title, {required bool private}) =>
      unawaited(history.record(url, title: title, private: private));
  tabs.onNotAPage = (Uri url) => unawaited(history.forget(url));
  tabs.onVisitTitle = (Uri url, String title) =>
      unawaited(history.retitle(url, title));
  final BookmarkService bookmarkService = BookmarkService(
    services.localDatabase,
    guard,
  );
  await bookmarkService.load();
  final BookmarksProvider bookmarks = BookmarksProvider(bookmarkService);
  final FindProvider find = FindProvider(engine: services.engine, tabs: tabs);
  // Before any web view exists: what private tabs left when the app was last
  // closed is erased.
  final IncognitoCleanupService incognitoCleanup = IncognitoCleanupService(
    services.localDatabase,
    guard,
    services.engine,
  );
  await incognitoCleanup.load();
  await incognitoCleanup.clean();
  final IncognitoProvider incognito = IncognitoProvider(tabs, incognitoCleanup);
  final SessionRestoreService sessionRestore = SessionRestoreService(
    tabs: tabs,
    store: services.keyValueStore,
    lifecycle: lifecycle,
    guard: guard,
  );
  // Restore before saving starts, so the restored tabs are not written back.
  if (settings.value.startupMode == StartupMode.continueSession) {
    await sessionRestore.restore();
  }
  lifecycle.start();
  sessionRestore.start();
  // After the restore, so a link another app opened is added to the restored
  // tabs instead of being replaced by them.
  final IncomingLinkService incomingLinks = IncomingLinkService(
    links: services.incomingLinks,
    tabs: tabs,
  );
  await incomingLinks.start();

  return AppDependencies(
    settings: settings,
    theme: ThemeProvider(settings),
    locale: LocaleProvider(settings),
    tabs: tabs,
    errorHandler: errorHandler,
    launcher: services.launcher,
    share: services.share,
    appInfo: services.appInfo,
    sessionRestore: sessionRestore,
    incognito: incognito,
    tabLifecycle: lifecycle,
    persistenceGuard: guard,
    thumbnails: thumbnails,
    feedback: FeedbackProvider(),
    blocklist: blocklist,
    siteSettings: siteSettings,
    featureFlags: featureFlags,
    adblock: adblock,
    urlPolicy: urlPolicy,
    engineHost: engineHost,
    engine: services.engine,
    find: find,
    suggestions: SuggestionProvider(
      bookmarks: bookmarks,
      history: history,
      tabs: tabs,
      historyEnabled: () => settings.value.historyEnabled,
    ),
    history: history,
    bookmarks: bookmarks,
    downloads: downloads,
    downloadService: downloadService,
    incomingLinks: incomingLinks,
    defaultBrowser: services.defaultBrowser,
    permissions: services.permissions,
    pdfRenderer: services.pdfRenderer,
    pdfFetch: PdfFetchService(services.httpClient),
  );
}
