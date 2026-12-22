import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Pages for the integration tests, kept as strings so none of them ships in
/// the app. They are served from a loopback server because the app refuses to
/// show `data:` addresses as pages.
abstract final class Fixtures {
  static String page(String title, {String? body}) =>
      '<!doctype html><html><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width,initial-scale=1">'
      '<title>$title</title></head>'
      '<body>${body ?? '<h1>$title</h1>'}</body></html>';

  /// A page about 7,000 CSS pixels tall, so there is room to scroll.
  static String tall(String title) => page(
    title,
    body:
        '<h1>$title</h1>'
        '${List<String>.generate(120, (int i) => '<p style="height:60px;margin:0">Line $i</p>').join()}',
  );

  /// A page that asks for one script a blocklist should stop and one it
  /// should not, and has an element a blocklist should hide.
  static final String adPage = page(
    'Ad page',
    body:
        '<script src="/ads/blocked.js"></script>'
        '<script src="/ok.js"></script>'
        '<div id="promo">Promo</div><div id="content">Content</div>',
  );

  /// A page of 100 small images, each with an address of its own so none comes
  /// from the cache. [run] makes the addresses new for every load.
  static String perf(String run) => page(
    'Perf $run',
    body: List<String>.generate(
      100,
      (int i) => '<img width="1" height="1" src="/p/$i.gif?run=$run">',
    ).join(),
  );

  /// A page that reports, in its title, whether JavaScript ran, how wide the
  /// layout is, whether the user agent says desktop, and its own query (so a
  /// title left from an earlier page cannot be mistaken for this one's). It
  /// measures shortly after the page has loaded, not while it is still being
  /// parsed: the desktop viewport script corrects the layout width just after
  /// the page's own viewport tag is read, so a script that measures during
  /// parsing sees the width from before. With JavaScript off the title stays
  /// "Static".
  static final String behaviorPage = page(
    'Static',
    body:
        '<script>window.addEventListener("load", function () {'
        'setTimeout(function () {'
        'document.title = "js " + window.innerWidth + " " + '
        'navigator.userAgent.includes("X11") + " " + (location.search || "-");'
        '}, 300);});</script>',
  );

  /// A small valid PDF: [pages] pages of 612 x 792 points, each with a black
  /// square 200 points wide at 100, 100 from the bottom left.
  static Uint8List pdf({required int pages}) {
    final StringBuffer out = StringBuffer('%PDF-1.4\n');
    final List<int> offsets = <int>[];
    void object(String body) {
      offsets.add(out.length);
      out.write('${offsets.length} 0 obj\n$body\nendobj\n');
    }

    final List<String> kids = <String>[
      for (int i = 0; i < pages; i++) '${3 + i * 2} 0 R',
    ];
    object('<< /Type /Catalog /Pages 2 0 R >>');
    object('<< /Type /Pages /Kids [${kids.join(' ')}] /Count $pages >>');
    const String content = '0 0 0 rg 100 100 200 200 re f';
    for (int i = 0; i < pages; i++) {
      object(
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
        '/Contents ${4 + i * 2} 0 R >>',
      );
      object('<< /Length ${content.length} >>\nstream\n$content\nendstream');
    }
    final int xref = out.length;
    out.write('xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n');
    for (final int offset in offsets) {
      out.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
    }
    out.write(
      'trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R >>\n'
      'startxref\n$xref\n%%EOF\n',
    );
    return Uint8List.fromList(latin1.encode(out.toString()));
  }

  /// A page that shows an alert, a confirm and a prompt shortly after it has
  /// loaded, then puts what it got back in its title: `done <confirm> <prompt>`.
  static final String dialogsPage = page(
    'Static',
    body:
        '<script>window.addEventListener("load", function () {'
        'setTimeout(function () {'
        'alert("hello");'
        'var c = confirm("sure?");'
        'var p = prompt("name?", "def");'
        'document.title = "done " + c + " " + p;'
        '}, 200);});</script>',
  );

  /// A page that is one link, filling the screen, to a page in a new window.
  static final String openerPage = page(
    'Opener',
    body:
        '<a href="/a" target="_blank" '
        'style="display:block;height:100vh;font-size:40px">open</a>',
  );

  /// A page that is one block, filling the screen, which makes a blob of
  /// [bytes] bytes and downloads it with a link, as a page does for "Export".
  static String blobPage(int bytes) => page(
    'Blob',
    body:
        // The stage and any error are kept so a failing test can say how far
        // the page got.
        "<script>window.__stage='loaded';window.__errs=[];"
        "window.addEventListener('error',function(e){"
        'window.__errs.push(String(e.message));});</script>'
        '<div style="height:100vh;font-size:40px" onclick="(function(){'
        "window.__stage='clicked';"
        'var n=$bytes;var a=new Uint8Array(n);'
        'for(var i=0;i<n;i++){a[i]=(i*7)%251;}'
        "window.__stage='built';"
        "var b=new Blob([a],{type:'application/octet-stream'});"
        "var l=document.createElement('a');"
        "l.href=window.URL.createObjectURL(b);l.download='made.bin';"
        'document.body.appendChild(l);'
        'window.__active=navigator.userActivation.isActive;'
        "l.click();window.__stage='done';})()\">save</div>",
  );

  /// A page that is one form button, filling the screen, which posts a form
  /// to an address that answers with a file.
  static final String formPage = page(
    'Form',
    body:
        '<form method="post" action="/export.csv">'
        '<input type="hidden" name="from" value="2026-01-01">'
        '<button style="display:block;width:100%;height:100vh;font-size:40px">'
        'Export</button></form>',
  );

  /// A page with three of one word, for find in page.
  static final String wordsPage = page(
    'Words',
    body: '<p>cat one</p><p>cat two</p><p>cat three</p>',
  );

  /// A page that is one link, filling the screen.
  static final String holdLinkPage = page(
    'Hold link',
    body:
        '<a href="/a" style="display:block;height:100vh;font-size:40px">'
        'hold</a>',
  );

  /// A page that is one image that is also a link, filling the screen.
  static final String holdImagePage = page(
    'Hold image',
    body:
        '<a href="/a"><img src="/p/held.gif" '
        'style="display:block;width:100vw;height:100vh"></a>',
  );

  /// A page that is one block, filling the screen, that opens a window with
  /// `window.open` when tapped.
  static final String scriptOpenPage = page(
    'Script opener',
    body:
        '<div style="height:100vh;font-size:40px" '
        'onclick="window.open(\'/a\')">open</div>',
  );

  /// A page that is one block, filling the screen, that asks for full screen
  /// when tapped.
  static final String fullscreenPage = page(
    'Full screen',
    body:
        '<div style="height:100vh;font-size:40px" '
        'onclick="document.documentElement.requestFullscreen()">full</div>',
  );

  static final Map<String, String> scripts = <String, String>{
    '/ads/blocked.js': 'window.adLoaded=true;',
    '/ok.js': 'window.okLoaded=true;',
  };

  /// A 1x1 transparent GIF.
  static final List<int> gif = base64Decode(
    'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
  );

  static final Map<String, String> pages = <String, String>{
    '/adpage': adPage,
    '/behavior': behaviorPage,
    '/dialogs': dialogsPage,
    '/opener': openerPage,
    '/blob-5mb': blobPage(5 * 1024 * 1024),
    '/blob-25mb': blobPage(25 * 1024 * 1024),
    '/form-page': formPage,
    '/script-open': scriptOpenPage,
    '/fullscreen': fullscreenPage,
    '/words': wordsPage,
    '/hold-link': holdLinkPage,
    '/hold-image': holdImagePage,
    '/a': page('Page A'),
    '/b': page('Page B'),
    '/tall1': tall('Tall 1'),
    '/tall2': tall('Tall 2'),
    '/tall3': tall('Tall 3'),
  };
}

/// Serves [Fixtures.pages] on a free loopback port of the device the tests run
/// on.
class FixtureServer {
  FixtureServer._(this._server);

  final HttpServer _server;

  /// The paths (without queries) the web view has asked for with GET, in order.
  final List<String> requested = <String>[];

  /// Paths asked for with HEAD. A browser has no reason to send one for a page
  /// or its resources; the plugin's content blocker once sent one for every
  /// address it checked (D-115).
  final List<String> heads = <String>[];

  /// The headers of each request for a file under `/files/`.
  final List<Map<String, String?>> fileRequests = <Map<String, String?>>[];

  /// The `Range` header of each request for `/files/big.bin`.
  final List<String?> rangeRequests = <String?>[];

  /// The body of each POST to `/export.csv`.
  final List<String> posts = <String>[];

  /// Byte [i] of the files served under `/files/`.
  static int byteAt(int i) => (i * 7) % 251;

  static const int secretSize = 300 * 1024;
  static const int bigSize = 3 * 1024 * 1024;

  static Future<FixtureServer> start() async {
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final FixtureServer fixture = FixtureServer._(server);
    server.listen(fixture._handle);
    return fixture;
  }

  Uri uri(String path) =>
      Uri.parse('http://${_server.address.host}:${_server.port}$path');

  Future<void> _serveFile(HttpRequest request) async {
    final HttpResponse response = request.response;
    final String path = request.uri.path;
    fileRequests.add(<String, String?>{
      'path': path,
      'cookie': request.headers.value('cookie'),
      'user-agent': request.headers.value('user-agent'),
      'referer': request.headers.value('referer'),
    });
    try {
      if (path == '/files/secret.bin') {
        // Only for someone who is signed in.
        if (!(request.headers.value('cookie') ?? '').contains('session=ok')) {
          response.statusCode = HttpStatus.forbidden;
          await response.close();
          return;
        }
        response.headers
          ..contentType = ContentType.binary
          ..set('Content-Disposition', 'attachment; filename="secret.bin"');
        response.add(<int>[for (int i = 0; i < secretSize; i++) byteAt(i)]);
        await response.close();
        return;
      }
      if (path == '/files/big.bin') {
        // Served slowly, and from where the client asks to start.
        final String? range = request.headers.value('range');
        rangeRequests.add(range);
        int start = 0;
        final RegExpMatch? match = range == null
            ? null
            : RegExp(r'bytes=(\d+)-').firstMatch(range);
        if (match != null) {
          start = int.parse(match.group(1)!);
          response.statusCode = HttpStatus.partialContent;
          response.headers.set(
            'Content-Range',
            'bytes $start-${bigSize - 1}/$bigSize',
          );
        }
        response.headers
          ..set('Accept-Ranges', 'bytes')
          ..set('ETag', '"big-1"')
          ..set('Content-Disposition', 'attachment; filename="big.bin"')
          ..contentType = ContentType.binary
          ..contentLength = bigSize - start;
        for (int offset = start; offset < bigSize; offset += 65536) {
          final int end = offset + 65536 < bigSize ? offset + 65536 : bigSize;
          response.add(<int>[for (int i = offset; i < end; i++) byteAt(i)]);
          await response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        await response.close();
        return;
      }
      response.statusCode = HttpStatus.notFound;
      await response.close();
    } on Exception {
      // The client stopped (a pause or a cancel); nothing more to send.
    }
  }

  Future<void> _serveExport(HttpRequest request) async {
    final HttpResponse response = request.response;
    if (request.method != 'POST') {
      response.statusCode = HttpStatus.methodNotAllowed;
      await response.close();
      return;
    }
    posts.add(await utf8.decoder.bind(request).join());
    response.headers
      ..contentType = ContentType('text', 'csv')
      ..set('Content-Disposition', 'attachment; filename="report.csv"');
    response.add(utf8.encode('a,b\n1,2\n'));
    await response.close();
  }

  void _handle(HttpRequest request) {
    final String path = request.uri.path;
    if (path.startsWith('/files/')) {
      unawaited(_serveFile(request));
      return;
    }
    if (path == '/export.csv') {
      unawaited(_serveExport(request));
      return;
    }
    (request.method == 'HEAD' ? heads : requested).add(path);
    final HttpResponse response = request.response;
    if (path.startsWith('/p/') && path.endsWith('.gif')) {
      response.headers.contentType = ContentType('image', 'gif');
      response.add(Fixtures.gif);
      response.close();
      return;
    }
    if (path == '/doc.pdf') {
      response.headers.contentType = ContentType('application', 'pdf');
      response.add(Fixtures.pdf(pages: 3));
      response.close();
      return;
    }
    final String? script = Fixtures.scripts[path];
    if (script != null) {
      response.headers.contentType = ContentType(
        'application',
        'javascript',
        charset: 'utf-8',
      );
      response.add(utf8.encode(script));
      response.close();
      return;
    }
    final String? body = path == '/perf'
        ? Fixtures.perf(request.uri.queryParameters['run'] ?? '0')
        : Fixtures.pages[path];
    if (body == null) {
      response.statusCode = HttpStatus.notFound;
    } else {
      response.headers.contentType = ContentType.html;
      response.add(utf8.encode(body));
    }
    response.close();
  }

  Future<void> close() => _server.close(force: true);
}
