import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/app_constants.dart';
import 'package:tahorbrowser/core/contracts/browser_engine.dart';
import 'package:tahorbrowser/core/models/site_setting.dart';
import 'package:tahorbrowser/core/providers/site_settings_provider.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/core/services/site_behavior_binding.dart';
import 'package:tahorbrowser/core/services/site_settings_service.dart';
import 'package:tahorbrowser/core/storage/persistence_guard.dart';

import 'support/fakes.dart';

void main() {
  late FakeBrowserEngine engine;
  late TabsProvider tabs;
  late SiteSettingsProvider sites;
  late SiteBehaviorBinding binding;
  int ids = 0;

  setUp(() {
    engine = FakeBrowserEngine();
    tabs = TabsProvider(
      engine: engine,
      searchEngine: () => AppConstants.engineById('duckduckgo'),
      idGenerator: () => 't${ids++}',
    );
    sites = SiteSettingsProvider(
      service: SiteSettingsService(FakeSiteDatabase(), PersistenceGuard()),
      tabs: tabs,
    );
    binding = SiteBehaviorBinding(
      engine: engine,
      siteSettings: sites,
      tabs: tabs,
    );
  });

  tearDown(() {
    binding.dispose();
    sites.dispose();
  });

  SiteBehavior behavior(String url) =>
      engine.siteBehaviorResolver!(Uri.parse(url));

  group('what the engine is told', () {
    test('a site with no settings is treated as the default', () {
      expect(behavior('https://example.com/'), const SiteBehavior());
    });

    test('JavaScript off for a site', () async {
      await sites.update(
        'example.com',
        (SiteSetting s) => s.copyWith(jsEnabled: false),
      );
      expect(behavior('https://example.com/x').javaScript, isFalse);
      expect(behavior('https://other.com/x').javaScript, isTrue);
    });

    test('the desktop version for a site', () async {
      await sites.update(
        'example.com',
        (SiteSetting s) => s.copyWith(desktopMode: true),
      );
      expect(behavior('https://example.com/').desktop, isTrue);
      expect(behavior('https://other.com/').desktop, isFalse);
    });

    test('www and a port belong to the same site', () async {
      await sites.update(
        'example.com',
        (SiteSetting s) => s.copyWith(desktopMode: true),
      );
      expect(behavior('https://www.example.com/').desktop, isTrue);
      expect(behavior('http://example.com:8080/').desktop, isTrue);
    });

    test('a site set back to mobile is mobile', () async {
      await sites.update(
        'example.com',
        (SiteSetting s) => s.copyWith(desktopMode: true),
      );
      await sites.update(
        'example.com',
        (SiteSetting s) => s.copyWith(desktopMode: false),
      );
      expect(behavior('https://example.com/').desktop, isFalse);
    });

    test('Google\'s sign-in host is never shown as desktop', () async {
      await sites.update(
        'accounts.google.com',
        (SiteSetting s) => s.copyWith(desktopMode: true),
      );
      expect(behavior('https://accounts.google.com/').desktop, isFalse);
    });

    test('pages that are not web pages get the default', () async {
      await sites.update(
        'example.com',
        (SiteSetting s) => s.copyWith(jsEnabled: false),
      );
      expect(behavior('about:blank'), const SiteBehavior());
      expect(behavior('file:///example.com/x'), const SiteBehavior());
    });

    test('JavaScript and desktop are independent', () async {
      await sites.update(
        'example.com',
        (SiteSetting s) => s.copyWith(jsEnabled: false, desktopMode: true),
      );
      final SiteBehavior b = behavior('https://example.com/');
      expect(b.javaScript, isFalse);
      expect(b.desktop, isTrue);
    });
  });

  group('open tabs follow a change', () {
    test('every live tab is asked again when a site setting changes', () async {
      final String second = tabs.openTab(url: Uri.parse('https://a.com/'))!;
      engine.calls.clear();
      await sites.update(
        'example.com',
        (SiteSetting s) => s.copyWith(desktopMode: true),
      );
      final String first = tabs.value.tabs.first.id;
      expect(engine.calls, contains('refresh $first'));
      expect(engine.calls, contains('refresh $second'));
    });

    test('a hibernated tab is left alone', () async {
      final String first = tabs.value.tabs.first.id;
      final String second = tabs.openTab(url: Uri.parse('https://a.com/'))!;
      tabs.selectTab(first);
      tabs.markHibernated(second);
      expect(tabs.value.isLive(second), isFalse);
      engine.calls.clear();
      await sites.update(
        'example.com',
        (SiteSetting s) => s.copyWith(jsEnabled: false),
      );
      expect(engine.calls.where((String c) => c == 'refresh $second'), isEmpty);
    });
  });

  test('after dispose the engine is left alone', () async {
    binding.dispose();
    expect(engine.siteBehaviorResolver, isNull);
    engine.calls.clear();
    await sites.update(
      'example.com',
      (SiteSetting s) => s.copyWith(jsEnabled: false),
    );
    expect(engine.calls.where((String c) => c.startsWith('refresh')), isEmpty);
  });

  group('SiteBehavior', () {
    test('compares by what it holds', () {
      expect(
        const SiteBehavior(),
        const SiteBehavior(javaScript: true, desktop: false),
      );
      expect(const SiteBehavior(desktop: true), isNot(const SiteBehavior()));
      expect(
        const SiteBehavior(javaScript: false),
        isNot(const SiteBehavior()),
      );
      expect(
        const SiteBehavior(desktop: true).hashCode,
        const SiteBehavior(desktop: true).hashCode,
      );
    });
  });
}
