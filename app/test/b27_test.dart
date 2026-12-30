import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/route_names.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/providers/incognito_provider.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/core/services/incognito_cleanup_service.dart';
import 'package:tahorbrowser/core/storage/persistence_guard.dart';
import 'package:tahorbrowser/platform/common/inappwebview_engine_base.dart';
import 'package:tahorbrowser/screens/browser_screen.dart';
import 'package:tahorbrowser/screens/incognito_home.dart';
import 'package:tahorbrowser/widgets/core/icon_chip.dart';

import 'support/fakes.dart';
import 'support/test_app.dart';

void main() {
  Finder chip(String label) => find.byWidgetPredicate(
    (Widget w) => w is IconChip && w.semanticLabel == label,
  );

  test('protected media is refused to a private tab', () {
    final List<PermissionResourceType> asked = <PermissionResourceType>[
      PermissionResourceType.PROTECTED_MEDIA_ID,
    ];
    expect(
      permissionResponseFor(asked, const {}, protectedMedia: false).action,
      PermissionResponseAction.DENY,
    );
    expect(
      permissionResponseFor(asked, const {}).action,
      PermissionResponseAction.GRANT,
    );
  });

  test('a failed erase is tried again, a done one is forgotten', () async {
    final FakeBrowserEngine engine = FakeBrowserEngine();
    final IncognitoCleanupService cleanup = IncognitoCleanupService(
      FakeLocalDatabase(),
      PersistenceGuard(),
      engine,
    );
    await cleanup.note('a.example');
    await cleanup.note('a.example');
    engine.failClearing = true;
    await cleanup.clean();
    expect(cleanup.hosts, <String>{'a.example'});
    engine.failClearing = false;
    await cleanup.clean();
    expect(engine.cleared.single, <String>{'a.example'});
    expect(cleanup.hosts, isEmpty);
    await cleanup.clean();
    expect(engine.cleared, hasLength(1));
  });

  appTest('sites are erased when the last private tab closes', (
    WidgetTester tester,
  ) async {
    final TestApp app = await TestApp.pump(tester);
    final TabsProvider tabs = app.deps.tabs;
    final String one = tabs.openTab(isIncognito: true)!;
    final String two = tabs.openTab(isIncognito: true)!;
    tabs.handleEvent(PageStarted(one, Uri.parse('https://a.example/x')));
    tabs.handleEvent(PageStarted(two, Uri.parse('https://b.example/')));
    await tester.pump();
    final IncognitoProvider incognito = app.deps.incognito;
    expect(incognito.hasPrivateTabs, isTrue);

    tabs.closeTab(one);
    await tester.pump(const Duration(seconds: 2));
    expect(app.engine.cleared, isEmpty);
    tabs.closeTab(two);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(app.engine.cleared.single, <String>{'a.example', 'b.example'});
  });

  appTest('the bin closes only the kind of tab listed', (
    WidgetTester tester,
  ) async {
    final TestApp app = await TestApp.pump(tester);
    final TabsProvider tabs = app.deps.tabs;
    final String normal = tabs.value.activeTab.id;
    tabs.openTab(isIncognito: true);
    await tester.pumpAndSettle();
    unawaited(
      Navigator.of(tester.element(find.byType(BrowserScreen)))
          .pushNamed<void>(RouteNames.tabs),
    );
    await tester.pumpAndSettle();
    await tester.tap(chip('Close all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close all').last);
    await tester.pumpAndSettle();
    expect(tabs.value.tabs.map((t) => t.id), <String>[normal]);
    await tester.pump(const Duration(seconds: 2));
  });

  appTest('a private tab says what is kept and offers no site settings', (
    WidgetTester tester,
  ) async {
    final TestApp app = await TestApp.pump(tester);
    app.deps.tabs.openTab(isIncognito: true);
    await tester.pumpAndSettle();
    expect(find.byType(IncognitoHome), findsOneWidget);
    expect(find.textContaining('Sign-ins are shared'), findsOneWidget);
    app.deps.tabs.handleEvent(
      PageStarted(
        app.deps.tabs.value.activeTab.id,
        Uri.parse('https://a.example/'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Private tab'), findsOneWidget);
    await tester.tap(chip('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('New private tab'), findsOneWidget);
    expect(find.text('Site settings'), findsNothing);
    expect(find.text('Desktop site'), findsNothing);
  });
}
