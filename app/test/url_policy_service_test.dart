import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/services/url_policy_service.dart';

void main() {
  final UrlPolicyService service = UrlPolicyService();

  NavigationDecision decide(
    String url, {
    bool main = true,
    bool gesture = false,
  }) => service.decide(
    NavigationRequest(
      tabId: 't',
      uri: Uri.parse(url),
      isMainFrame: main,
      hasGesture: gesture,
    ),
  );

  void expectAllow(NavigationDecision d, [String? reason]) =>
      expect(d, isA<AllowNavigation>(), reason: reason);
  void expectBlock(NavigationDecision d, [String? reason]) =>
      expect(d, isA<BlockNavigation>(), reason: reason);

  group('web pages', () {
    test('http and https load, with or without a tap, in any frame', () {
      for (final String url in <String>[
        'http://a.com',
        'https://a.com/x?y=1',
        'HTTPS://A.COM',
      ]) {
        expectAllow(decide(url), url);
        expectAllow(decide(url, gesture: true), url);
        expectAllow(decide(url, main: false), url);
      }
    });

    test('a blank page and blob addresses load', () {
      expectAllow(decide('about:blank'));
      expectAllow(decide('blob:https://a.com/uuid'));
      expectAllow(decide('blob:https://a.com/uuid', main: false));
    });
  });

  group('blocked', () {
    test('code, local files and other risky addresses never load', () {
      for (final String url in <String>[
        'javascript:alert(1)',
        'vbscript:x',
        'file:///etc/passwd',
        'content://media/1',
        'filesystem:https://a.com/f',
        'view-source:https://a.com',
        'ftp://files.example.com',
      ]) {
        expectBlock(decide(url, gesture: true), url);
        expectBlock(decide(url), url);
      }
    });

    test('about pages other than blank are blocked', () {
      expectBlock(decide('about:config', gesture: true));
      expectBlock(decide('about:srcdoc'));
    });

    test(
      'a data address cannot be the page itself, but frames may use one',
      () {
        expectBlock(decide('data:text/html,<h1>x</h1>', gesture: true));
        expectAllow(decide('data:image/png;base64,AAAA', main: false));
      },
    );

    test('an address without a scheme is blocked', () {
      expectBlock(decide('/relative/path'));
    });
  });

  group('links to other apps', () {
    test('a tap hands the address to the other app', () {
      for (final String url in <String>[
        'tel:+123',
        'mailto:a@b.co',
        'sms:+123',
        'market://details?id=com.x',
        'intent://scan/#Intent;scheme=zxing;end',
        'geo:0,0?q=cafe',
        'spotify:track:1',
        'whatsapp://send?text=hi',
      ]) {
        final NavigationDecision d = decide(url, gesture: true);
        expect(d, isA<OpenExternally>(), reason: url);
        expect((d as OpenExternally).uri, Uri.parse(url), reason: url);
      }
    });

    test('without a tap, a page cannot launch another app', () {
      for (final String url in <String>[
        'tel:+123',
        'intent://x#Intent;end',
        'spotify:track:1',
      ]) {
        expectBlock(decide(url), url);
        expectBlock(decide(url, main: false), url);
      }
    });
  });

  test('the scheme lists do not overlap', () {
    final Set<String> all = <String>{
      ...UrlPolicyService.webSchemes,
      ...UrlPolicyService.appSchemes,
      ...UrlPolicyService.blockedSchemes,
    };
    expect(
      all.length,
      UrlPolicyService.webSchemes.length +
          UrlPolicyService.appSchemes.length +
          UrlPolicyService.blockedSchemes.length,
    );
  });

  group('HTTPS-only mode', () {
    DateTime now = DateTime(2026, 12, 1, 12);
    bool on = true;
    late UrlPolicyService policy;

    NavigationRequest req(
      String url, {
      String tab = 't1',
      bool main = true,
      bool gesture = true,
    }) => NavigationRequest(
      tabId: tab,
      uri: Uri.parse(url),
      isMainFrame: main,
      hasGesture: gesture,
    );

    setUp(() {
      now = DateTime(2026, 12, 1, 12);
      on = true;
      policy = UrlPolicyService(httpsOnly: () => on, clock: () => now);
    });

    test('an http page is replaced by its https version', () {
      final NavigationDecision d = policy.decide(
        req('http://example.com/a?b=1'),
      );
      expect(d, isA<RedirectNavigation>());
      expect(
        (d as RedirectNavigation).uri,
        Uri.parse('https://example.com/a?b=1'),
      );
    });

    test('a redirect nobody tapped is upgraded too', () {
      expect(
        policy.decide(req('http://example.com/', gesture: false)),
        isA<RedirectNavigation>(),
      );
    });

    test('an https page and a frame or image on http are left alone', () {
      expect(
        policy.decide(req('https://example.com/')),
        isA<AllowNavigation>(),
      );
      expect(
        policy.decide(req('http://example.com/x.png', main: false)),
        isA<AllowNavigation>(),
      );
    });

    test('off, nothing is upgraded', () {
      on = false;
      expect(policy.decide(req('http://example.com/')), isA<AllowNavigation>());
    });

    test('the setting is read at each decision', () {
      on = false;
      expect(policy.decide(req('http://a.com/')), isA<AllowNavigation>());
      on = true;
      expect(policy.decide(req('http://b.com/')), isA<RedirectNavigation>());
    });

    test('addresses that cannot have a certificate are never upgraded', () {
      for (final String url in <String>[
        'http://localhost/',
        'http://localhost:8080/x',
        'http://app.localhost/',
        'http://127.0.0.1:3000/',
        'http://192.168.1.20/',
        'http://10.0.0.5/admin',
        'http://printer.local/',
        'http://intranet/',
        'http://[::1]:8080/',
      ]) {
        expect(policy.decide(req(url)), isA<AllowNavigation>(), reason: url);
      }
    });

    test('a host the person allowed loads over http', () {
      policy.allowHttp('Example.com');
      expect(policy.httpAllowed('example.com'), isTrue);
      expect(policy.decide(req('http://example.com/')), isA<AllowNavigation>());
      expect(
        policy.decide(req('http://other.com/')),
        isA<RedirectNavigation>(),
      );
    });

    test(
      'a secure version that sends us back to http is not upgraded in a loop',
      () {
        expect(
          policy.decide(req('http://example.com/')),
          isA<RedirectNavigation>(),
        );
        now = now.add(const Duration(seconds: 1));
        expect(
          policy.decide(req('http://example.com/')),
          isA<AllowNavigation>(),
        );
      },
    );

    test('later, the same host is upgraded again', () {
      policy.decide(req('http://example.com/'));
      now = now.add(
        UrlPolicyService.upgradeLoopWindow + const Duration(seconds: 1),
      );
      expect(
        policy.decide(req('http://example.com/')),
        isA<RedirectNavigation>(),
      );
    });

    test('the loop guard is per tab', () {
      policy.decide(req('http://example.com/', tab: 'a'));
      expect(
        policy.decide(req('http://example.com/', tab: 'b')),
        isA<RedirectNavigation>(),
      );
    });

    test('the upgraded address is handed back once', () {
      policy.decide(req('http://example.com/page'));
      expect(
        policy.takePendingUpgrade('t1'),
        Uri.parse('http://example.com/page'),
      );
      expect(policy.takePendingUpgrade('t1'), isNull);
    });

    test('nothing is pending where nothing was upgraded', () {
      expect(policy.takePendingUpgrade('t1'), isNull);
      policy.decide(req('https://example.com/'));
      expect(policy.takePendingUpgrade('t1'), isNull);
    });

    test('pending upgrades are kept per tab', () {
      policy.decide(req('http://a.com/', tab: 'a'));
      policy.decide(req('http://b.com/', tab: 'b'));
      expect(policy.takePendingUpgrade('a'), Uri.parse('http://a.com/'));
      expect(policy.takePendingUpgrade('b'), Uri.parse('http://b.com/'));
    });
  });

  group('httpsVersion', () {
    test('keeps path, query and fragment', () {
      expect(
        UrlPolicyService.httpsVersion(
          Uri.parse('http://example.com/a/b?c=d#e'),
        ),
        Uri.parse('https://example.com/a/b?c=d#e'),
      );
    });

    test('drops port 80 and keeps any other port', () {
      expect(
        UrlPolicyService.httpsVersion(Uri.parse('http://example.com:80/x')),
        Uri.parse('https://example.com/x'),
      );
      expect(
        UrlPolicyService.httpsVersion(Uri.parse('http://example.com:8080/x')),
        Uri.parse('https://example.com:8080/x'),
      );
    });

    test('keeps user info', () {
      expect(
        UrlPolicyService.httpsVersion(Uri.parse('http://u:p@example.com:80/x')),
        Uri.parse('https://u:p@example.com/x'),
      );
    });

    test('a bare host', () {
      expect(
        UrlPolicyService.httpsVersion(Uri.parse('http://example.com')),
        Uri.parse('https://example.com'),
      );
    });
  });

  group('sign-in pages that refuse embedded browsers', () {
    test('Google\'s authorization pages are recognised', () {
      for (final String url in <String>[
        'https://accounts.google.com/o/oauth2/v2/auth?client_id=x',
        'https://accounts.google.com/o/oauth2/auth',
        'https://accounts.google.com/signin/oauth/consent',
      ]) {
        expect(UrlPolicyService.needsSystemBrowser(Uri.parse(url)), isTrue);
      }
    });

    test(
      'other pages are not, including Google\'s own sign-in and look-alikes',
      () {
        for (final String url in <String>[
          'https://accounts.google.com/ServiceLogin',
          'https://www.google.com/search?q=oauth',
          'https://accounts.google.com.evil.net/o/oauth2/auth',
          'https://example.com/o/oauth2/auth',
        ]) {
          expect(UrlPolicyService.needsSystemBrowser(Uri.parse(url)), isFalse);
        }
      },
    );

    test('a 403 from Google\'s sign-in host is the block', () {
      final Uri google = Uri.parse('https://accounts.google.com/x');
      expect(UrlPolicyService.isEmbeddedBlock(google, 403), isTrue);
      expect(UrlPolicyService.isEmbeddedBlock(google, 404), isFalse);
      expect(
        UrlPolicyService.isEmbeddedBlock(
          Uri.parse('https://example.com/'),
          403,
        ),
        isFalse,
      );
    });
  });

  group('PDF pages open the viewer', () {
    test('a PDF in the main frame is not loaded; the viewer opens it', () {
      for (final String url in <String>[
        'https://a.com/x.pdf',
        'https://a.com/X.PDF?dl=1',
        'http://a.com/x.pdf',
      ]) {
        final NavigationDecision d = decide(url);
        expect(d, isA<OpenPdf>(), reason: url);
        expect((d as OpenPdf).uri, Uri.parse(url));
      }
    });

    test('a PDF inside a frame is the page\'s own business', () {
      expectAllow(decide('https://a.com/x.pdf', main: false));
    });

    test('other pages are untouched', () {
      expectAllow(decide('https://a.com/x.pdf.html'));
      expectAllow(decide('https://a.com/?f=x.pdf'));
    });

    test('with HTTPS-only the plain address is upgraded first', () {
      final UrlPolicyService strict = UrlPolicyService(httpsOnly: () => true);
      final NavigationDecision first = strict.decide(
        NavigationRequest(
          tabId: 't',
          uri: Uri.parse('http://a.com/x.pdf'),
          isMainFrame: true,
          hasGesture: true,
        ),
      );
      expect(first, isA<RedirectNavigation>());
      expect(
        strict.decide(
          NavigationRequest(
            tabId: 't',
            uri: (first as RedirectNavigation).uri,
            isMainFrame: true,
            hasGesture: true,
          ),
        ),
        isA<OpenPdf>(),
      );
    });
  });

  group('PDF addresses', () {
    test('are recognised by their extension, in any case', () {
      expect(
        UrlPolicyService.isPdfAddress(Uri.parse('https://a.com/x.pdf')),
        isTrue,
      );
      expect(
        UrlPolicyService.isPdfAddress(Uri.parse('https://a.com/X.PDF?dl=1')),
        isTrue,
      );
    });

    test('a page that only mentions pdf is not one', () {
      expect(
        UrlPolicyService.isPdfAddress(Uri.parse('https://a.com/pdf')),
        isFalse,
      );
      expect(
        UrlPolicyService.isPdfAddress(Uri.parse('https://a.com/x.pdf.html')),
        isFalse,
      );
      expect(
        UrlPolicyService.isPdfAddress(Uri.parse('https://a.com/?f=x.pdf')),
        isFalse,
      );
    });
  });
}
