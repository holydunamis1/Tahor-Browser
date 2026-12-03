import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tahorbrowser/core/blocklist/canonical_parser.dart';
import 'package:tahorbrowser/core/blocklist/content_rule_compiler.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/platform/common/isolate_runner.dart';
import 'package:tahorbrowser/platform/platform_factory.dart';

import '../test/support/blocklist_support.dart';
import 'support/fixtures.dart';
import 'support/test_app.dart';

/// Ad blocking on a real web view: a request the list names never reaches the
/// server, an element it names is hidden, a site can be exempted, and the
/// rules cost a page of 100 resources little time. Android only; iPhone rules
/// stay off until WebKit has accepted the lists (D-109).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const String host = '127.0.0.1';
  late FixtureServer server;
  late PlatformServices platform;

  setUpAll(() async {
    server = await FixtureServer.start();
    platform = await LiveApp.platformServices();
  });

  tearDownAll(() => server.close());

  setUp(() => LiveApp.resetStorage(platform));

  /// The app's bundled list files, replaced by a signed list of our own so the
  /// test knows exactly what is blocked.
  Future<Future<Uint8List> Function(String)> ownList() async {
    final TestSigner signer = await TestSigner.create();
    final Uint8List list = Uint8List.fromList(
      utf8.encode('block|/ads/blocked\\.js|*|*|*|*\nhide|*|#promo\n'),
    );
    final m = await signer.manifestFor(list, version: 1);
    final Map<String, Uint8List> assets = <String, Uint8List>{
      'assets/blocklist/canonical_blocklist.txt': list,
      'assets/blocklist/manifest.json': Uint8List.fromList(utf8.encode(m.json)),
      'assets/blocklist/manifest.sig': Uint8List.fromList(
        utf8.encode(m.signature),
      ),
      'assets/blocklist/update_public_key.txt': Uint8List.fromList(
        utf8.encode(base64Encode(signer.publicKey)),
      ),
    };
    return (String path) async =>
        assets[path] ?? (await rootBundle.load(path)).buffer.asUint8List();
  }

  Future<String> evalString(LiveApp app, String script) async =>
      '${await app.platform.engine.evaluate(app.deps.tabs.activeTab.id, script)}'
          .replaceAll('"', '');

  Future<void> loaded(WidgetTester tester, TabsProvider tabs, String title) =>
      pumpUntil(
        tester,
        () =>
            tabs.activeTab.title == title &&
            !tabs.value.activeRuntime.isLoading,
        what: '$title to finish loading',
      );

  /// Waits until [script] gives [expected], asking again as the page settles.
  Future<void> expectEval(
    WidgetTester tester,
    LiveApp app,
    String script,
    String expected,
  ) async {
    String last = '';
    for (int i = 0; i < 20; i++) {
      last = await evalString(app, script);
      if (last == expected) {
        return;
      }
      await pumpFor(tester, const Duration(milliseconds: 500));
    }
    fail('$script gave "$last", expected "$expected".');
  }

  testWidgets('a listed script never loads, an unlisted one does, and the '
      'listed element is hidden', (WidgetTester tester) async {
    final LiveApp app = await LiveApp.launch(
      tester,
      platform: platform,
      loadAssetBytes: await ownList(),
      backgroundRunner: runInIsolate,
    );
    final TabsProvider tabs = app.deps.tabs;
    await pumpUntil(
      tester,
      () => app.deps.blocklist.value.ruleCount == 2,
      what: 'the list to load',
    );
    // The rules are compiled on another isolate and handed to the live view.
    await pumpFor(tester, const Duration(seconds: 4));

    server.requested.clear();
    tabs.navigate(server.uri('/adpage').toString());
    await loaded(tester, tabs, 'Ad page');
    await pumpUntil(
      tester,
      () => server.requested.contains('/ok.js'),
      what: 'the unlisted script to be asked for',
    );

    expect(server.requested, contains('/ok.js'));
    expect(
      server.requested,
      isNot(contains('/ads/blocked.js')),
      reason: 'a listed request must never reach the network',
    );
    expect(
      server.heads,
      isEmpty,
      reason: 'checking a request must not send a request of its own',
    );
    expect(server.requested.where((String p) => p == '/ok.js').length, 1);
    await expectEval(tester, app, 'String(window.okLoaded === true)', 'true');
    await expectEval(tester, app, 'String(window.adLoaded === true)', 'false');
    await expectEval(
      tester,
      app,
      'getComputedStyle(document.getElementById("promo")).display',
      'none',
    );
    await expectEval(
      tester,
      app,
      'getComputedStyle(document.getElementById("content")).display',
      'block',
    );
    await app.shutDown(tester);
  });

  testWidgets('a site with blocking off loads the script and shows the '
      'element, and blocking returns when it is switched back on', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(
      tester,
      platform: platform,
      loadAssetBytes: await ownList(),
      backgroundRunner: runInIsolate,
    );
    final TabsProvider tabs = app.deps.tabs;
    await pumpUntil(
      tester,
      () => app.deps.blocklist.value.ruleCount == 2,
      what: 'the list to load',
    );
    await pumpFor(tester, const Duration(seconds: 4));
    tabs.navigate(server.uri('/adpage').toString());
    await loaded(tester, tabs, 'Ad page');

    try {
      server.requested.clear();
      await app.deps.siteSettings.setAdblock(host, enabled: false);
      // The page is reloaded for the person, so the change shows at once.
      await pumpUntil(
        tester,
        () => server.requested.contains('/ads/blocked.js'),
        what: 'the listed script to load once blocking is off for the site',
      );
      await expectEval(tester, app, 'String(window.adLoaded === true)', 'true');
      await expectEval(
        tester,
        app,
        'getComputedStyle(document.getElementById("promo")).display',
        'block',
      );

      server.requested.clear();
      await app.deps.siteSettings.setAdblock(host, enabled: true);
      await pumpUntil(
        tester,
        () => server.requested.contains('/ok.js'),
        what: 'the page to reload with blocking on',
      );
      await pumpFor(tester, const Duration(seconds: 1));
      expect(server.requested, isNot(contains('/ads/blocked.js')));
      await expectEval(
        tester,
        app,
        'getComputedStyle(document.getElementById("promo")).display',
        'none',
      );
    } finally {
      await app.deps.siteSettings.setAdblock(host, enabled: true);
    }
    await app.shutDown(tester);
  });

  /// The performance gate: with the real bundled list compiled, a page of 100
  /// resources loads within 15% of the time it takes with blocking off.
  testWidgets('the real list costs a 100-resource page little load time', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(
      tester,
      platform: platform,
      backgroundRunner: runInIsolate,
    );
    final TabsProvider tabs = app.deps.tabs;
    await pumpUntil(
      tester,
      () => app.deps.blocklist.value.ruleCount > 100000,
      what: 'the bundled list to load',
      timeout: const Duration(seconds: 90),
    );

    int runs = 0;
    Future<int> loadMillis() async {
      final String run = '${runs++}';
      tabs.navigate(server.uri('/perf?run=$run').toString());
      await loaded(tester, tabs, 'Perf $run');
      final String ms = await evalString(
        app,
        'String(Math.round(performance.getEntriesByType("navigation")[0]'
        '.loadEventEnd))',
      );
      return int.parse(ms);
    }

    int median(List<int> v) => (List<int>.of(v)..sort())[v.length ~/ 2];

    Future<List<int>> measure({required bool blocking}) async {
      await app.deps.settings.setAdblockEnabled(blocking);
      await pumpFor(tester, const Duration(seconds: 6));
      await loadMillis(); // the first load of a mode warms it up
      return <int>[for (int i = 0; i < 5; i++) await loadMillis()];
    }

    final List<int> off1 = await measure(blocking: false);
    final List<int> on1 = await measure(blocking: true);
    final List<int> off2 = await measure(blocking: false);
    final List<int> on2 = await measure(blocking: true);
    // Where does any cost come from? The same page with only the host rules,
    // only the path rules, and only the first 100 entries.
    final List<Map<String, Object?>> every = ContentRuleCompiler.compileAndroid(
      parseCanonical(app.deps.blocklist.canonicalText!).rules,
    ).entries;
    bool isHost(Map<String, Object?> e) =>
        ((e['trigger']! as Map<String, Object?>)['url-filter']! as String)
            .startsWith(
              '${ContentRuleCompiler.filterMark}'
              '${ContentRuleCompiler.hostListKind}',
            );
    final Map<String, List<Map<String, Object?>>> variants =
        <String, List<Map<String, Object?>>>{
          'hosts only': every.where(isHost).toList(),
          'paths only': every.where((e) => !isHost(e)).toList(),
          'first 100': every.take(100).toList(),
        };
    for (final MapEntry<String, List<Map<String, Object?>>> v
        in variants.entries) {
      await app.platform.engine.setContentRules(ContentRules(v.value));
      await pumpFor(tester, const Duration(seconds: 3));
      await loadMillis();
      final List<int> times = <int>[
        for (int i = 0; i < 3; i++) await loadMillis(),
      ];
      debugPrint(
        'ADBLOCK-PERF ${v.key} entries=${v.value.length} '
        'median=${median(times)}ms $times',
      );
    }
    final int off = median(<int>[...off1, ...off2]);
    final int on = median(<int>[...on1, ...on2]);
    debugPrint(
      'ADBLOCK-PERF off=${off}ms on=${on}ms '
      'ratio=${(on / off).toStringAsFixed(2)} '
      'entries=${(await app.deps.adblock.androidSet()).entries.length} '
      'off=$off1/$off2 on=$on1/$on2',
    );
    // The 100 images are requested from the loopback, so what is measured is
    // the rules' cost on every request, not the network.
    expect(
      on,
      lessThanOrEqualTo((off * 1.15).ceil() + 100),
      reason: 'blocking on=${on}ms, off=${off}ms (15% plus 100ms of noise)',
    );
    await app.shutDown(tester);
  });
}
