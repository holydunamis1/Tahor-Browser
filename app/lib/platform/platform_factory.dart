import '../core/contracts/app_info.dart';
import '../core/contracts/browser_engine.dart';
import '../core/contracts/cookie_store.dart';
import '../core/contracts/default_browser.dart';
import '../core/contracts/download_engine.dart';
import '../core/contracts/external_launcher.dart';
import '../core/contracts/file_store.dart';
import '../core/contracts/http_client.dart';
import '../core/contracts/incoming_links.dart';
import '../core/contracts/key_value_store.dart';
import '../core/contracts/fullscreen.dart';
import '../core/contracts/local_database.dart';
import '../core/contracts/pdf_viewer.dart';
import '../core/contracts/permissions.dart';
import '../core/contracts/share.dart';
import 'android/android_browser_engine.dart';
import 'android/android_default_browser.dart';
import 'android/android_external_launcher.dart';
import 'common/http_client_adapter.dart';
import 'common/background_downloader_engine.dart';
import 'common/io_file_store.dart';
import 'common/method_channel_incoming_links.dart';
import 'common/webview_cookie_store.dart';
import 'common/fullscreen_adapter.dart';
import 'common/package_info_app_info.dart';
import 'common/pdfrx_pdf_renderer.dart';
import 'common/permission_handler_permissions.dart';
import 'common/share_plus_share.dart';
import 'common/shared_prefs_key_value_store.dart';
import 'common/sqflite_local_database.dart';
import 'common/url_launcher_external_launcher.dart';
import 'ios/ios_browser_engine.dart';
import 'ios/ios_default_browser.dart';
import 'platform_info.dart';

/// Everything the app needs from the platform, chosen for the running
/// system. Later batches add fields.
class PlatformServices {
  const PlatformServices({
    required this.engine,
    required this.launcher,
    required this.share,
    required this.keyValueStore,
    required this.localDatabase,
    required this.fileStore,
    required this.httpClient,
    required this.appInfo,
    required this.permissions,
    required this.fullscreen,
    required this.pdfRenderer,
    required this.incomingLinks,
    required this.defaultBrowser,
    required this.downloadEngine,
    required this.cookieStore,
  });

  final BrowserEngine engine;
  final ExternalLauncher launcher;
  final Share share;
  final KeyValueStore keyValueStore;
  final LocalDatabase localDatabase;
  final FileStore fileStore;
  final ProgressHttpClient httpClient;
  final AppInfo appInfo;
  final Permissions permissions;
  final FullscreenController fullscreen;
  final PdfRenderer pdfRenderer;
  final IncomingLinks incomingLinks;
  final DefaultBrowser defaultBrowser;
  final DownloadEngine downloadEngine;
  final CookieStore cookieStore;
}

/// Builds the platform services. Used by the app's start-up code only.
Future<PlatformServices> createPlatformServices(PlatformInfo info) async {
  if (!info.isAndroid && !info.isIOS) {
    throw UnsupportedError('Tahor runs on Android and iOS.');
  }
  final ExternalLauncher launcher = info.isAndroid
      ? AndroidExternalLauncher()
      : UrlLauncherExternalLauncher();
  final BrowserEngine engine = info.isAndroid
      ? AndroidBrowserEngine(launcher: launcher)
      : IosBrowserEngine(launcher: launcher);
  return PlatformServices(
    engine: engine,
    launcher: launcher,
    share: SharePlusShare(),
    keyValueStore: SharedPrefsKeyValueStore(),
    // Created now, opened by the first feature that needs them.
    localDatabase: SqfliteLocalDatabase(),
    fileStore: IoFileStore(),
    httpClient: HttpPackageClient(),
    appInfo: await PackageInfoAppInfo.load(),
    permissions: const PermissionHandlerPermissions(),
    fullscreen: SystemChromeFullscreen(),
    pdfRenderer: const PdfrxPdfRenderer(),
    downloadEngine: BackgroundDownloaderEngine(isAndroid: info.isAndroid),
    cookieStore: WebViewCookieStore(),
    incomingLinks: MethodChannelIncomingLinks(),
    defaultBrowser: info.isAndroid
        ? AndroidDefaultBrowser()
        : const IosDefaultBrowser(
            // Set to true in the batch that adds `Runner.entitlements`, after
            // Apple grants the web-browser entitlement (B42).
            entitlementGranted: false,
          ),
  );
}
