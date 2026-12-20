import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/platform/common/webview_cookie_store.dart';

void main() {
  Cookie cookie(String name, Object? value, {bool? secure}) =>
      Cookie(name: name, value: value, isSecure: secure);

  test('cookies become one header, in order', () {
    expect(
      cookieHeader(<Cookie>[
        cookie('a', '1'),
        cookie('b', 'two'),
      ], secure: true),
      'a=1; b=two',
    );
  });

  test('no cookies is no header', () {
    expect(cookieHeader(<Cookie>[], secure: true), isNull);
  });

  test('a secure cookie is not sent over http', () {
    final List<Cookie> cookies = <Cookie>[
      cookie('open', '1'),
      cookie('locked', '2', secure: true),
    ];
    expect(cookieHeader(cookies, secure: false), 'open=1');
    expect(cookieHeader(cookies, secure: true), 'open=1; locked=2');
  });

  test('a cookie that could split or end the header is left out', () {
    expect(
      cookieHeader(<Cookie>[
        cookie('ok', 'fine'),
        cookie('bad', 'x; admin=1'),
        cookie('worse', 'a\r\nInjected: 1'),
        cookie('a;b', 'v'),
        cookie('', 'v'),
      ], secure: true),
      'ok=fine',
    );
  });

  test('a value that is not text is written as text', () {
    expect(cookieHeader(<Cookie>[cookie('n', 42)], secure: true), 'n=42');
  });
}
