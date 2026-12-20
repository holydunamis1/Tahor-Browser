import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/contracts/cookie_store.dart';

/// The cookies of the web views, read from the system's cookie store, for a
/// download that the app makes on a page's behalf.
class WebViewCookieStore implements CookieStore {
  WebViewCookieStore({CookieManager? manager}) : _manager = manager;

  CookieManager? _manager;

  CookieManager get _cookies => _manager ??= CookieManager.instance();

  @override
  Future<String?> cookieHeaderFor(Uri url) async {
    final List<Cookie> cookies = await _cookies.getCookies(
      url: WebUri.uri(url),
    );
    return cookieHeader(cookies, secure: url.isScheme('https'));
  }
}

/// A `Cookie` header from [cookies], or null when none may be sent. A cookie
/// that is marked secure is left out of a request that is not, and one whose
/// name or value could not be in a header is left out.
String? cookieHeader(List<Cookie> cookies, {required bool secure}) {
  final List<String> parts = <String>[];
  for (final Cookie cookie in cookies) {
    final String name = cookie.name;
    final String value = '${cookie.value}';
    if (name.isEmpty || (!secure && cookie.isSecure == true)) {
      continue;
    }
    if (_unsafe.hasMatch(name) || _unsafe.hasMatch(value)) {
      continue;
    }
    parts.add('$name=$value');
  }
  return parts.isEmpty ? null : parts.join('; ');
}

/// Characters that end or split a header value.
final RegExp _unsafe = RegExp(r'[;\r\n\u0000]');
