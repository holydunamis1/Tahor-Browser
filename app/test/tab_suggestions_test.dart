import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/app_constants.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/error/error_taxonomy.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/core/services/url_policy_service.dart';

import 'support/fakes.dart';

void main() {
  late FakeBrowserEngine engine;
  late UrlPolicyService policy;
  late TabsProvider tabs;
  late String tab;
  int ids = 0;

  setUp(() {
    engine = FakeBrowserEngine();
    policy = UrlPolicyService(httpsOnly: () => true);
    tabs = TabsProvider(
      engine: engine,
      searchEngine: () => AppConstants.engineById('duckduckgo'),
      takePendingUpgrade: policy.takePendingUpgrade,
      needsSystemBrowser: UrlPolicyService.needsSystemBrowser,
      isEmbeddedBlock: UrlPolicyService.isEmbeddedBlock,
      idGenerator: () => 't${ids++}',
    );
    tab = tabs.value.activeTab.id;
  });

  TabSuggestion? suggestion() => tabs.value.suggestionOf(tab);

  final Uri google = Uri.parse(
    'https://accounts.google.com/o/oauth2/v2/auth?client_id=x',
  );

  void upgrade(String http) => policy.decide(
    NavigationRequest(
      tabId: tab,
      uri: Uri.parse(http),
      isMainFrame: true,
      hasGesture: true,
    ),
  );

  group('use the system browser', () {
    test('Google\'s authorization page makes the offer', () {
      tabs.handleEvent(PageStarted(tab, google));
      expect(suggestion(), UseSystemBrowser(google));
    });

    test('an ordinary page makes none', () {
      tabs.handleEvent(PageStarted(tab, Uri.parse('https://example.com/')));
      expect(suggestion(), isNull);
    });

    test('going on to another page withdraws the offer', () {
      tabs.handleEvent(PageStarted(tab, google));
      tabs.handleEvent(PageStarted(tab, Uri.parse('https://example.com/')));
      expect(suggestion(), isNull);
    });

    test('a 403 from the sign-in host makes the offer', () {
      final Uri url = Uri.parse('https://accounts.google.com/x');
      tabs.handleEvent(
        HttpErrorReceived(tab, url: url, statusCode: 403, isMainFrame: true),
      );
      expect(suggestion(), UseSystemBrowser(url));
    });

    test('other errors and other hosts make none', () {
      tabs.handleEvent(
        HttpErrorReceived(
          tab,
          url: Uri.parse('https://accounts.google.com/x'),
          statusCode: 404,
          isMainFrame: true,
        ),
      );
      tabs.handleEvent(
        HttpErrorReceived(
          tab,
          url: Uri.parse('https://example.com/'),
          statusCode: 403,
          isMainFrame: true,
        ),
      );
      tabs.handleEvent(
        HttpErrorReceived(
          tab,
          url: Uri.parse('https://accounts.google.com/x'),
          statusCode: 403,
          isMainFrame: false,
        ),
      );
      expect(suggestion(), isNull);
    });

    test('dismissing it keeps it away for that site this session', () {
      tabs.handleEvent(PageStarted(tab, google));
      tabs.dismissSuggestion(tab);
      expect(suggestion(), isNull);
      tabs.handleEvent(PageStarted(tab, google));
      expect(suggestion(), isNull);
    });
  });

  group('the secure version would not load', () {
    test('a failed upgrade offers to continue over http', () {
      upgrade('http://example.com/page');
      tabs.handleEvent(const ErrorOccurred('x', NetworkError.timeout()));
      expect(
        suggestion(),
        isNull,
        reason: 'an event for another tab is ignored',
      );
      tabs.handleEvent(ErrorOccurred(tab, const NetworkError.timeout()));
      expect(
        suggestion(),
        HttpsUnavailable(Uri.parse('http://example.com/page')),
      );
    });

    test('with no network the secure version is not blamed', () {
      upgrade('http://example.com/');
      tabs.handleEvent(ErrorOccurred(tab, const NetworkError.offline()));
      expect(suggestion(), isNull);
    });

    test('an error with nothing upgraded offers nothing', () {
      tabs.handleEvent(ErrorOccurred(tab, const NetworkError.timeout()));
      expect(suggestion(), isNull);
    });

    test('a failure of something other than the page offers nothing', () {
      upgrade('http://example.com/');
      tabs.handleEvent(
        ErrorOccurred(tab, const NetworkError.timeout(), isMainFrame: false),
      );
      expect(suggestion(), isNull);
    });

    test('a page that loaded is no longer a pending upgrade', () {
      upgrade('http://example.com/');
      tabs.handleEvent(PageFinished(tab, Uri.parse('https://example.com/')));
      tabs.handleEvent(ErrorOccurred(tab, const NetworkError.timeout()));
      expect(suggestion(), isNull);
    });

    test('starting another page withdraws the offer', () {
      upgrade('http://example.com/');
      tabs.handleEvent(ErrorOccurred(tab, const NetworkError.timeout()));
      expect(suggestion(), isA<HttpsUnavailable>());
      tabs.handleEvent(PageStarted(tab, Uri.parse('https://other.com/')));
      expect(suggestion(), isNull);
    });

    test('dismissing it clears it', () {
      upgrade('http://example.com/');
      tabs.handleEvent(ErrorOccurred(tab, const NetworkError.timeout()));
      tabs.dismissSuggestion(tab);
      expect(suggestion(), isNull);
    });
  });

  test('offers are kept per tab', () {
    final String second = tabs.openTab(url: Uri.parse('https://a.com/'))!;
    tabs.handleEvent(PageStarted(second, google));
    expect(tabs.value.suggestionOf(second), isA<UseSystemBrowser>());
    expect(tabs.value.suggestionOf(tab), isNull);
  });

  test('an offer for an unknown tab is ignored', () {
    tabs.handleEvent(PageStarted('nope', google));
    expect(tabs.value.suggestions, isEmpty);
  });

  test('a new offer is a change the screen is told about', () {
    int notified = 0;
    tabs.addListener(() => notified++);
    tabs.handleEvent(PageStarted(tab, google));
    final int after = notified;
    tabs.handleEvent(PageStarted(tab, google));
    expect(notified, after, reason: 'the same offer again changes nothing');
  });
}
