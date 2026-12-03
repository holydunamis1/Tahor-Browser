import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/blocklist/blocklist_service.dart';
import 'package:tahorbrowser/core/blocklist/blocklist_verifier.dart';
import 'package:tahorbrowser/core/constants/app_constants.dart';
import 'package:tahorbrowser/core/providers/adblock_provider.dart';
import 'package:tahorbrowser/core/providers/feature_flags_provider.dart';
import 'package:tahorbrowser/core/providers/settings_provider.dart';
import 'package:tahorbrowser/core/providers/site_settings_provider.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/core/services/adblock_engine_binding.dart';
import 'package:tahorbrowser/core/services/settings_service.dart';
import 'package:tahorbrowser/core/services/site_settings_service.dart';
import 'package:tahorbrowser/core/storage/persistence_guard.dart';

import 'support/blocklist_support.dart';
import 'support/fakes.dart';

void main() {
  late TestSigner signer;
  late FakeHttpClient http;
  late FakeBrowserEngine engine;
  late BlocklistService blocklist;
  late SettingsProvider settings;
  late SiteSettingsProvider sites;
  late FeatureFlagsProvider flags;
  late AdblockProvider adblock;
  late TabsProvider tabs;
  late String pageTab;
  AdblockEngineBinding? binding;
  int counter = 0;

  Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

  Future<void> publish() async {
    final Uint8List list = bytes('block|new\\.one|*|*|*|*\nhide|*|.promo\n');
    final m = await signer.manifestFor(list, version: 2);
    http.answer(AppUrls.blocklistManifest, utf8.encode(m.json));
    http.answer(AppUrls.blocklistSignature, utf8.encode(m.signature));
    http.answer(AppUrls.blocklistLatest, list);
  }

  Future<void> start({RuleTarget target = RuleTarget.android}) async {
    binding = AdblockEngineBinding(
      engine: engine,
      adblock: adblock,
      tabs: tabs,
      target: target,
    );
    await pumpEventQueue();
  }

  List<Map<String, Object?>> entries() => engine.contentRules.entries;

  Map<String, Object?> triggerOf(Map<String, Object?> entry) =>
      entry['trigger']! as Map<String, Object?>;

  setUp(() async {
    counter = 0;
    signer = await TestSigner.create();
    http = FakeHttpClient();
    engine = FakeBrowserEngine();
    final FakeKeyValueStore store = FakeKeyValueStore();
    blocklist = BlocklistService(
      http: http,
      files: FakeFileStore(),
      verifier: BlocklistVerifier(signer.publicKey),
      loadAssetBytes: await tinyBlocklistAssets(signer: signer),
      appVersion: '0.1.0',
    );
    await blocklist.initialize();
    settings = SettingsProvider(service: SettingsService(store));
    await settings.load();
    tabs = TabsProvider(
      engine: engine,
      searchEngine: () => AppConstants.engineById('duckduckgo'),
      idGenerator: () => 't${counter++}',
    );
    pageTab = tabs.openTab(url: Uri.parse('https://a.com/'))!;
    sites = SiteSettingsProvider(
      service: SiteSettingsService(FakeSiteDatabase(), PersistenceGuard()),
      tabs: tabs,
    );
    flags = FeatureFlagsProvider(blocklist);
    adblock = AdblockProvider(
      blocklist: blocklist,
      settings: settings,
      sites: sites,
      flags: flags,
      store: store,
    );
  });

  tearDown(() {
    binding?.dispose();
    binding = null;
    adblock.dispose();
    flags.dispose();
    sites.dispose();
  });

  group('network rules', () {
    test('the engine gets the compiled list once it is loaded', () async {
      await start();
      expect(engine.contentRulesCalls, 1);
      expect(entries(), isNotEmpty);
      expect(
        triggerOf(entries().first)['url-filter'],
        allOf(startsWith('\u0001P'), contains(r'.*tiny\.one.*')),
        reason: 'a prefiltered pattern list whose expression is opened to the whole address',
      );
    });

    test('turning blocking off sends no rules and reloads the page', () async {
      await start();
      await settings.setAdblockEnabled(false);
      await pumpEventQueue();
      expect(engine.contentRules.isEmpty, isTrue);
      expect(engine.calls, contains('reload $pageTab'));
    });

    test('turning it back on sends the rules again', () async {
      await start();
      await settings.setAdblockEnabled(false);
      await pumpEventQueue();
      await settings.setAdblockEnabled(true);
      await pumpEventQueue();
      expect(entries(), isNotEmpty);
    });

    test('exempting a site changes the rules and reloads the page', () async {
      await start();
      await sites.setAdblock('a.com', enabled: false);
      await pumpEventQueue();
      expect(
        triggerOf(entries().first)['unless-top-url'],
        contains('https://a.com/'),
      );
      expect(engine.calls, contains('reload $pageTab'));
    });

    test('a newer list is applied without reloading anything', () async {
      await start();
      engine.calls.clear();
      await publish();
      await blocklist.refresh();
      await pumpEventQueue();
      expect(engine.contentRulesCalls, 2);
      expect(
        triggerOf(entries().first)['url-filter'],
        allOf(startsWith('\u0001P'), contains(r'.*new\.one.*')),
      );
      expect(engine.calls.where((String c) => c.startsWith('reload')), isEmpty);
    });

    test(
      'a setting that changes nothing about blocking sends nothing',
      () async {
        await start();
        await settings.setBlocklistAutoUpdate(true);
        await pumpEventQueue();
        expect(engine.contentRulesCalls, 1);
      },
    );

    test('a page that is not showing anything is not reloaded', () async {
      tabs.closeTab(pageTab);
      await start();
      await settings.setAdblockEnabled(false);
      await pumpEventQueue();
      expect(engine.calls.where((String c) => c.startsWith('reload')), isEmpty);
    });

    test('an engine that applies no rules is given none', () async {
      engine.appliesContentRules = false;
      await start();
      expect(engine.contentRules.isEmpty, isTrue);
    });

    test('iPhone gets the single list, with hiding in it', () async {
      await start(target: RuleTarget.ios);
      final List<String> types = <String>[
        for (final Map<String, Object?> e in entries())
          (e['action']! as Map<String, Object?>)['type']! as String,
      ];
      expect(types, containsAll(<String>['block', 'css-display-none']));
    });

    test('after dispose the engine is left alone', () async {
      await start();
      binding!.dispose();
      binding = null;
      final int before = engine.contentRulesCalls;
      await settings.setAdblockEnabled(false);
      await pumpEventQueue();
      expect(engine.contentRulesCalls, before);
      expect(engine.pageScripts, isNull);
    });
  });

  group('element hiding', () {
    test('a page gets the script that hides the list\'s selectors', () async {
      await start();
      final String? script = engine.pageScripts!(Uri.parse('https://a.com/x'));
      expect(script, contains('.promo'));
      expect(script, contains('display:none'));
    });

    test('a site with blocking off gets nothing', () async {
      await start();
      await sites.setAdblock('a.com', enabled: false);
      expect(engine.pageScripts!(Uri.parse('https://a.com/x')), isEmpty);
      expect(engine.pageScripts!(Uri.parse('https://www.a.com/x')), isEmpty);
      expect(
        engine.pageScripts!(Uri.parse('https://b.com/x')),
        contains('.promo'),
      );
    });

    test('turning blocking off everywhere gives nothing', () async {
      await start();
      await settings.setAdblockEnabled(false);
      expect(engine.pageScripts!(Uri.parse('https://b.com/')), isEmpty);
    });

    test('addresses that are not web pages get nothing', () async {
      await start();
      expect(engine.pageScripts!(Uri.parse('about:blank')), isNull);
      expect(engine.pageScripts!(Uri.parse('file:///x.html')), isNull);
      expect(engine.pageScripts!(Uri.parse('https:///nohost')), isNull);
    });
  });
}
