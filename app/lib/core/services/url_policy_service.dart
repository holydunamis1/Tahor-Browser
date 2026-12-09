import '../contracts/browser_engine.dart';

/// Decides what happens to every navigation a web view is about to make.
///
/// Web pages load; links to other apps open them, but only when the person
/// tapped (a page must never launch apps by itself); and anything that could
/// run code or read local files is blocked.
///
/// With HTTPS-only mode on, a main-frame `http` address is replaced by its
/// `https` version. If that fails to load, [takePendingUpgrade] hands back the
/// address that was upgraded so the person can be told and may continue over
/// HTTP for that site ([allowHttp]).
class UrlPolicyService {
  UrlPolicyService({bool Function()? httpsOnly, DateTime Function()? clock})
    : _httpsOnly = httpsOnly ?? _never,
      _clock = clock ?? DateTime.now;

  static bool _never() => false;

  final bool Function() _httpsOnly;
  final DateTime Function() _clock;

  /// Hosts the person agreed to load over plain HTTP, for this session.
  final Set<String> _httpAllowed = <String>{};

  /// The last upgrade made in each tab.
  final Map<String, ({Uri httpUri, DateTime at})> _upgrades =
      <String, ({Uri httpUri, DateTime at})>{};

  /// A secure version that sends the browser straight back to `http` would
  /// loop. An upgrade of the same host within this time of the last one is
  /// not made.
  static const Duration upgradeLoopWindow = Duration(seconds: 5);

  /// Schemes that load in the web view.
  static const Set<String> webSchemes = <String>{'http', 'https'};

  /// Schemes handed to another app when the person tapped a link.
  static const Set<String> appSchemes = <String>{
    'tel',
    'mailto',
    'sms',
    'market',
    'intent',
    'geo',
  };

  /// Schemes that are never loaded or opened.
  static const Set<String> blockedSchemes = <String>{
    'javascript',
    'vbscript',
    'file',
    'content',
    'filesystem',
    'view-source',
    'ftp',
  };

  /// The decision for [request]. Never throws.
  NavigationDecision decide(NavigationRequest request) {
    final String scheme = request.uri.scheme.toLowerCase();

    if (scheme.isEmpty) {
      return const BlockNavigation();
    }
    if (webSchemes.contains(scheme)) {
      return _web(request, scheme);
    }
    if (blockedSchemes.contains(scheme)) {
      return const BlockNavigation();
    }
    if (scheme == 'about') {
      return request.uri.toString().toLowerCase() == 'about:blank'
          ? const AllowNavigation()
          : const BlockNavigation();
    }
    if (scheme == 'blob') {
      return const AllowNavigation();
    }
    if (scheme == 'data') {
      // Pages use data addresses inside frames and images. Opening one as
      // the page itself is a phishing trick, so only frames may.
      return request.isMainFrame
          ? const BlockNavigation()
          : const AllowNavigation();
    }
    // A link to another app (a store, a phone number, an app's own scheme).
    // Without a tap it is a script or a redirect: block it.
    return request.hasGesture
        ? OpenExternally(request.uri)
        : const BlockNavigation();
  }

  NavigationDecision _web(NavigationRequest request, String scheme) {
    final NavigationDecision decision = _webWithUpgrade(request, scheme);
    // A PDF is shown by our viewer, not the web view. It is asked after the
    // upgrade, so an `http` address is first sent to its secure version.
    if (decision is AllowNavigation &&
        request.isMainFrame &&
        isPdfAddress(request.uri)) {
      return OpenPdf(request.uri);
    }
    return decision;
  }

  NavigationDecision _webWithUpgrade(NavigationRequest request, String scheme) {
    if (scheme != 'http' || !request.isMainFrame || !_httpsOnly()) {
      return const AllowNavigation();
    }
    final String host = request.uri.host.toLowerCase();
    if (host.isEmpty ||
        _httpAllowed.contains(host) ||
        cannotHaveCertificate(host)) {
      return const AllowNavigation();
    }
    final DateTime now = _clock();
    final ({Uri httpUri, DateTime at})? last = _upgrades[request.tabId];
    if (last != null &&
        last.httpUri.host.toLowerCase() == host &&
        now.difference(last.at) < upgradeLoopWindow) {
      // The secure version sent us back here: stop upgrading, load it.
      _upgrades.remove(request.tabId);
      return const AllowNavigation();
    }
    _upgrades[request.tabId] = (httpUri: request.uri, at: now);
    return RedirectNavigation(httpsVersion(request.uri));
  }

  /// The `https` version of an `http` address. An explicit port 80 is dropped,
  /// since it would be the wrong port for HTTPS.
  static Uri httpsVersion(Uri uri) {
    final String rest = uri.toString().substring(4);
    final String authority = uri.authority;
    final String secureAuthority = uri.hasPort && uri.port == 80
        ? authority.substring(0, authority.length - 3)
        : authority;
    return Uri.parse(
      'https${rest.replaceFirst('//$authority', '//$secureAuthority')}',
    );
  }

  /// Hosts that cannot have a certificate a browser would accept, so they are
  /// never upgraded: names on the local network, `localhost`, and addresses.
  static bool cannotHaveCertificate(String host) {
    final String h = host.toLowerCase();
    if (h == 'localhost' || h.endsWith('.localhost') || h.endsWith('.local')) {
      return true;
    }
    if (h.contains(':')) {
      return true; // an IPv6 address
    }
    if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(h)) {
      return true;
    }
    return !h.contains('.'); // a single-label name, as on an intranet
  }

  /// The address that was upgraded in [tabId], once. Called when the secure
  /// version failed to load, and when it loaded (to forget it).
  Uri? takePendingUpgrade(String tabId) => _upgrades.remove(tabId)?.httpUri;

  /// Lets [host] load over plain HTTP for the rest of the session.
  void allowHttp(String host) => _httpAllowed.add(host.toLowerCase());

  /// True when [host] may load over plain HTTP.
  bool httpAllowed(String host) => _httpAllowed.contains(host.toLowerCase());

  /// True when [uri] is Google's OAuth authorization page, which refuses to
  /// run in an embedded web view (`disallowed_useragent`). The person is
  /// offered the system browser.
  static bool needsSystemBrowser(Uri uri) =>
      uri.host.toLowerCase() == 'accounts.google.com' &&
      (uri.path.startsWith('/o/oauth2/') ||
          uri.path.startsWith('/signin/oauth'));

  /// True when a main-frame answer with [status] from [uri] is the sign-in
  /// block: Google answers an embedded browser's request with 403.
  static bool isEmbeddedBlock(Uri uri, int status) =>
      status == 403 && uri.host.toLowerCase() == 'accounts.google.com';

  /// True when [uri] names a PDF by its file extension. A PDF at an address
  /// without one (the type is only in the response) is not recognised.
  static bool isPdfAddress(Uri uri) => uri.path.toLowerCase().endsWith('.pdf');
}
