import 'package:flutter/foundation.dart';

import '../blocklist/blocklist_service.dart';
import '../blocklist/content_rule_compiler.dart';
import '../blocklist/cosmetic_filter.dart';
import '../contracts/key_value_store.dart';
import '../models/blocklist_rule.dart';
import '../blocklist/canonical_parser.dart';
import '../utils/background.dart';
import '../storage/storage_keys.dart';
import 'feature_flags_provider.dart';
import 'settings_provider.dart';
import 'site_settings_provider.dart';

/// Everything about ad blocking in one place: whether it is on, for which
/// sites, which list is in use, and the compiled rules for the engine. It
/// notifies whenever any of that changes, which is the engine's cue to apply
/// the rules again.
class AdblockProvider extends ChangeNotifier {
  AdblockProvider({
    required this.blocklist,
    required this.settings,
    required this.sites,
    required this.flags,
    required this._store,
    DateTime Function()? clock,
    BackgroundRunner? runner,
  }) : _clock = clock ?? DateTime.now,
       _runner = runner ?? runHere {
    blocklist.addListener(_changed);
    settings.addListener(_changed);
    sites.addListener(_changed);
    flags.addListener(_changed);
  }

  /// How long after a check the weekly refresh waits.
  static const Duration autoRefreshInterval = Duration(days: 7);

  final BlocklistService blocklist;
  final SettingsProvider settings;
  final SiteSettingsProvider sites;
  final FeatureFlagsProvider flags;
  final KeyValueStore _store;
  final DateTime Function() _clock;
  final BackgroundRunner _runner;

  CosmeticFilter? _cosmetic;
  int _cosmeticVersion = -1;
  String? _iosKey;
  IosRuleLists? _ios;
  String? _androidKey;
  AndroidRuleSet? _android;
  String? _iosSingleKey;
  IosSingleList? _iosSingle;

  void _changed() => notifyListeners();

  /// The global switch.
  bool get enabled => settings.value.adblockEnabled;

  /// Whether ads are blocked on [host]: the global switch and the site's own.
  bool enabledFor(String host) => enabled && sites.forHost(host).adblockEnabled;

  /// Sites with ad blocking turned off.
  List<String> get exceptionHosts => sites.adblockExceptions;

  /// Identifies the rules compiled right now.
  String get cacheKey =>
      ContentRuleCompiler.cacheKey(blocklist.value.version, exceptionHosts);

  List<BlocklistRule> get rules => blocklist.rules;

  /// Selectors to hide on [host]; none when ad blocking is off there.
  List<String> selectorsFor(String host) {
    if (!enabledFor(host)) {
      return const <String>[];
    }
    if (_cosmetic == null || _cosmeticVersion != blocklist.value.version) {
      _cosmetic = CosmeticFilter(blocklist.rules);
      _cosmeticVersion = blocklist.value.version;
    }
    return _cosmetic!.selectorsFor(host);
  }

  /// WebKit lists for the current list and exceptions; compiled once per
  /// [cacheKey].
  Future<IosRuleLists> iosLists() async {
    final String key = cacheKey;
    if (_ios != null && _iosKey == key) {
      return _ios!;
    }
    final List<BlocklistRule> source = blocklist.rules;
    final List<String> hosts = exceptionHosts;
    final IosRuleLists out = await _runner<IosRuleLists>(
      () => ContentRuleCompiler.compileIos(source, exceptionHosts: hosts),
    );
    _iosKey = key;
    _ios = out;
    return out;
  }

  /// One WebKit list, which is what the web view plugin takes; compiled once
  /// per [cacheKey].
  Future<IosSingleList> iosSingle() async {
    final String key = cacheKey;
    if (_iosSingle != null && _iosSingleKey == key) {
      return _iosSingle!;
    }
    final IosSingleList out = await _compileIn<IosSingleList>(
      _runner,
      blocklist.canonicalText,
      blocklist.rules,
      _iosSingleJob,
      exceptionHosts,
    );
    _iosSingleKey = key;
    _iosSingle = out;
    return out;
  }

  /// Android content blockers for the current list and per-site exceptions;
  /// compiled once per [cacheKey].
  Future<AndroidRuleSet> androidSet() async {
    final String key = cacheKey;
    if (_android != null && _androidKey == key) {
      return _android!;
    }
    final AndroidRuleSet out = await _compileIn<AndroidRuleSet>(
      _runner,
      blocklist.canonicalText,
      blocklist.rules,
      _androidJob,
      exceptionHosts,
    );
    _androidKey = key;
    _android = out;
    return out;
  }

  /// Whether the manifest in use allows refreshing the list.
  bool get canRefresh => flags.isEnabled(FeatureFlag.blocklistRefresh);

  /// Checks the website now. Remembers when, so the weekly check can tell.
  Future<RefreshOutcome> refreshNow() async {
    final RefreshOutcome outcome = await blocklist.refresh();
    await _remember();
    return outcome;
  }

  /// The weekly check: runs only when the person turned it on, refreshing is
  /// allowed, and a week has passed since the last check. Quiet on failure.
  Future<void> autoRefreshIfDue() async {
    if (!settings.value.blocklistAutoUpdate || !canRefresh) {
      return;
    }
    final int? last = await _lastCheckMillis();
    if (last != null &&
        _clock().difference(DateTime.fromMillisecondsSinceEpoch(last)) <
            autoRefreshInterval) {
      return;
    }
    await blocklist.refresh(background: true);
    await _remember();
  }

  Future<int?> _lastCheckMillis() async {
    try {
      return await _store.getInt(StorageKeys.blocklistLastCheck);
    } on Object {
      return null;
    }
  }

  Future<void> _remember() async {
    try {
      await _store.setInt(
        StorageKeys.blocklistLastCheck,
        _clock().millisecondsSinceEpoch,
      );
    } on Object {
      // Not remembering only means the next start checks again.
    }
  }

  @override
  void dispose() {
    blocklist.removeListener(_changed);
    settings.removeListener(_changed);
    sites.removeListener(_changed);
    flags.removeListener(_changed);
    super.dispose();
  }
}

typedef _Compile<R> = R Function(List<BlocklistRule> rules, List<String> hosts);

/// Compiles on [runner]. When the list's text is known the job starts from it
/// and parses it there, so only a string is copied between isolates; if not,
/// the parsed rules are sent. Two functions, because a closure copies
/// everything in its scope that any closure of that scope uses.
Future<R> _compileIn<R>(
  BackgroundRunner runner,
  String? text,
  List<BlocklistRule> rules,
  _Compile<R> compile,
  List<String> hosts,
) => text == null
    ? _compileRules<R>(runner, rules, compile, hosts)
    : _compileText<R>(runner, text, compile, hosts);

Future<R> _compileRules<R>(
  BackgroundRunner runner,
  List<BlocklistRule> rules,
  _Compile<R> compile,
  List<String> hosts,
) => runner<R>(() => compile(rules, hosts));

Future<R> _compileText<R>(
  BackgroundRunner runner,
  String text,
  _Compile<R> compile,
  List<String> hosts,
) => runner<R>(() => compile(parseCanonical(text).rules, hosts));

IosSingleList _iosSingleJob(List<BlocklistRule> rules, List<String> hosts) =>
    ContentRuleCompiler.compileIosSingle(rules, exceptionHosts: hosts);

AndroidRuleSet _androidJob(List<BlocklistRule> rules, List<String> hosts) =>
    ContentRuleCompiler.compileAndroid(rules, exceptionHosts: hosts);
