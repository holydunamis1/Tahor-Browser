/// User agents for the desktop version of a site.
///
/// Chrome on Android sends `Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36
/// (KHTML, like Gecko) Chrome/<major>.0.0.0 Safari/537.36` when a desktop site
/// is requested: the platform and device are fixed, the minor version is
/// zeros (user-agent reduction). This builds the same string from the web
/// view's own, taking only the major Chrome version from it.
///
/// iPhone does not use this: WebKit's own desktop content mode sets the user
/// agent and the layout together.
String desktopUserAgent(String defaultUserAgent) {
  final String? major = chromeMajorVersion(defaultUserAgent);
  if (major == null) {
    // Not a Chrome-based web view: there is no honest desktop string to build.
    return defaultUserAgent;
  }
  return 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like '
      'Gecko) Chrome/$major.0.0.0 Safari/537.36';
}

/// The major Chrome version in [userAgent], or null when it names none.
String? chromeMajorVersion(String userAgent) =>
    RegExp(r'Chrome/(\d+)').firstMatch(userAgent)?.group(1);

/// True when [host] must keep the web view's own user agent whatever the
/// site mode is. Google's secure browser policy asks embedded browsers to
/// identify themselves honestly on its sign-in pages, and sending another
/// browser's string there does not get around it.
bool keepsOwnUserAgent(String host) {
  final String h = host.toLowerCase();
  return h == 'accounts.google.com';
}
