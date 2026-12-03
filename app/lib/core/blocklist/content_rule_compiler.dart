import 'dart:convert';

import '../models/blocklist_rule.dart';

/// WebKit content-rule lists for iPhone.
class IosRuleLists {
  const IosRuleLists(this.lists, {this.ruleCount = 0, this.skipped = 0});

  /// Each entry is the JSON text of one rule list, ready to compile with
  /// WebKit. Every list has at most the limit given to the compiler.
  final List<String> lists;
  final int ruleCount;

  /// Rules left out because WebKit cannot express them.
  final int skipped;
}

/// One WebKit rule list, in the shape the web view plugin takes.
class IosSingleList {
  const IosSingleList(this.entries, {this.truncated = 0, this.skipped = 0});

  final List<Map<String, Object?>> entries;

  /// Rules left out to stay under WebKit's limit.
  final int truncated;
  final int skipped;
}

/// Content blockers for Android's web view.
class AndroidRuleSet {
  const AndroidRuleSet(
    this.entries, {
    this.droppedAllows = 0,
    this.truncated = 0,
    this.skipped = 0,
  });

  /// Rules in WebKit's JSON shape (`trigger` and `action`); the engine turns
  /// each into the plugin's content blocker.
  final List<Map<String, Object?>> entries;

  /// Exception rules, which Android's matcher cannot honour.
  final int droppedAllows;

  /// Rules left out because of the entry cap.
  final int truncated;

  final int skipped;
}

/// One blocklist model, two outputs.
///
/// iPhone: every rule type, split into lists of at most [webKitListLimit]
/// rules (WebKit allows 150,000 per list). Exceptions are `ignore-previous-rules`
/// and follow the blocks of each list, so they cancel them.
///
/// Android: host blocks are merged into a few large alternation patterns, other
/// rules stay one by one, all under a hard cap, because Android's matcher slows
/// down with many entries. Exceptions are dropped and counted.
abstract final class ContentRuleCompiler {
  static const int webKitListLimit = 50000;
  static const int androidEntryCap = 5000;
  static const int androidHostsPerEntry = 5000;
  static const int androidPathsPerEntry = 1000;

  /// Identifies a compiled result: the list version and the per-site
  /// exceptions it was compiled with.
  static String cacheKey(int version, Iterable<String> exceptionHosts) {
    final List<String> hosts = exceptionHosts.toSet().toList()..sort();
    int hash = 0x811c9dc5;
    for (final int unit in hosts.join(',').codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 'v$version-${hash.toRadixString(16).padLeft(8, '0')}';
  }

  /// The plugin's resource types leave out `popup`, and it drops a type it
  /// does not know, which would turn a popup-only rule into one for every
  /// type. So popup is removed here, and a rule that was only for popups is
  /// left out (see [_popupOnly]).
  static List<String> typesWithoutPopup(List<String> types) => <String>[
    for (final String t in types)
      if (t != 'popup') t,
  ];

  static bool _popupOnly(NetworkRule r) =>
      r.types.isNotEmpty && typesWithoutPopup(r.types).isEmpty;

  static Map<String, Object?> _trigger(
    NetworkRule rule, {
    bool dropPopup = false,
  }) => <String, Object?>{
    'url-filter': rule.urlFilter,
    if (rule.types.isNotEmpty)
      'resource-type': dropPopup ? typesWithoutPopup(rule.types) : rule.types,
    if (rule.party != RuleParty.any)
      'load-type': <String>[
        rule.party == RuleParty.third ? 'third-party' : 'first-party',
      ],
    if (rule.ifDomains.isNotEmpty)
      'if-domain': <String>[for (final String d in rule.ifDomains) '*$d'],
    if (rule.unlessDomains.isNotEmpty)
      'unless-domain': <String>[
        for (final String d in rule.unlessDomains) '*$d',
      ],
  };

  /// WebKit allows `if-domain` or `unless-domain` in one trigger, not both.
  static bool _expressible(NetworkRule r, {bool dropPopup = false}) =>
      !(r.ifDomains.isNotEmpty && r.unlessDomains.isNotEmpty) &&
      !(dropPopup && _popupOnly(r));

  static Map<String, Object?> _exception(String host) => <String, Object?>{
    'trigger': <String, Object?>{
      'url-filter': '.*',
      'if-domain': <String>['*$host'],
    },
    'action': <String, Object?>{'type': 'ignore-previous-rules'},
  };

  /// Sorts [rules] into WebKit entries by kind.
  static ({
    List<Map<String, Object?>> blocks,
    List<Map<String, Object?>> allows,
    List<Map<String, Object?>> hides,
    int skipped,
  })
  _classifyIos(List<BlocklistRule> rules, {bool dropPopup = false}) {
    final List<Map<String, Object?>> blocks = <Map<String, Object?>>[];
    final List<Map<String, Object?>> allows = <Map<String, Object?>>[];
    final List<Map<String, Object?>> hides = <Map<String, Object?>>[];
    int skipped = 0;
    for (final BlocklistRule rule in rules) {
      switch (rule) {
        case BlockRule() when _expressible(rule, dropPopup: dropPopup):
          blocks.add(<String, Object?>{
            'trigger': _trigger(rule, dropPopup: dropPopup),
            'action': <String, Object?>{'type': 'block'},
          });
        case AllowRule() when _expressible(rule, dropPopup: dropPopup):
          allows.add(<String, Object?>{
            'trigger': _trigger(rule, dropPopup: dropPopup),
            'action': <String, Object?>{'type': 'ignore-previous-rules'},
          });
        case HideRule():
          hides.add(<String, Object?>{
            'trigger': <String, Object?>{
              'url-filter': '.*',
              if (rule.domains.isNotEmpty)
                'if-domain': <String>[
                  for (final String d in rule.domains) '*$d',
                ],
            },
            'action': <String, Object?>{
              'type': 'css-display-none',
              'selector': rule.selector,
            },
          });
        default:
          skipped++;
      }
    }
    return (blocks: blocks, allows: allows, hides: hides, skipped: skipped);
  }

  static List<Map<String, Object?>> _iosExceptions(Iterable<String> hosts) =>
      <Map<String, Object?>>[
        for (final String host in (hosts.toSet().toList()..sort()))
          _exception(host),
      ];

  /// WebKit lists of at most [listLimit] rules each. Not used by the app yet:
  /// the plugin compiles one list per web view (see [compileIosSingle]).
  static IosRuleLists compileIos(
    List<BlocklistRule> rules, {
    Iterable<String> exceptionHosts = const <String>[],
    int listLimit = webKitListLimit,
  }) {
    final c = _classifyIos(rules);
    final List<Map<String, Object?>> blocks = c.blocks;
    final List<Map<String, Object?>> hides = c.hides;
    int skipped = c.skipped;
    final List<Map<String, Object?>> exceptions = _iosExceptions(
      exceptionHosts,
    );
    // Allows and exceptions are appended to every list, so they must leave
    // room for rules. Allows beyond a quarter of a list are dropped.
    final int allowRoom = listLimit ~/ 4;
    final List<Map<String, Object?>> keptAllows = c.allows.length > allowRoom
        ? c.allows.sublist(0, allowRoom)
        : c.allows;
    skipped += c.allows.length - keptAllows.length;

    final List<String> lists = <String>[];
    int total = 0;
    void emit(
      List<Map<String, Object?>> body,
      List<Map<String, Object?>> tail,
    ) {
      final int room = listLimit - tail.length;
      if (room <= 0) {
        return;
      }
      for (int i = 0; i < body.length; i += room) {
        final List<Map<String, Object?>> chunk = body.sublist(
          i,
          i + room > body.length ? body.length : i + room,
        );
        lists.add(jsonEncode(<Map<String, Object?>>[...chunk, ...tail]));
        total += chunk.length;
      }
    }

    emit(blocks, <Map<String, Object?>>[...keptAllows, ...exceptions]);
    emit(hides, exceptions);
    return IosRuleLists(lists, ruleCount: total, skipped: skipped);
  }

  /// WebKit's limit for one list.
  static const int webKitHardLimit = 150000;

  /// A single WebKit list, because `flutter_inappwebview` compiles one list
  /// per web view. Order matters: blocks, then allows, then hiding, then the
  /// per-site exceptions, which cancel everything before them on their sites.
  /// A list over [limit] is cut (hiding first, then blocks) and counted, so
  /// WebKit is never handed more than it accepts.
  static IosSingleList compileIosSingle(
    List<BlocklistRule> rules, {
    Iterable<String> exceptionHosts = const <String>[],
    int limit = 140000,
  }) {
    final c = _classifyIos(rules, dropPopup: true);
    final List<Map<String, Object?>> exceptions = _iosExceptions(
      exceptionHosts,
    );
    int room = limit - exceptions.length;
    if (room < 0) {
      room = 0;
    }
    final List<Map<String, Object?>> allows = c.allows.length > room ~/ 4
        ? c.allows.sublist(0, room ~/ 4)
        : c.allows;
    room -= allows.length;
    final List<Map<String, Object?>> blocks = c.blocks.length > room
        ? c.blocks.sublist(0, room)
        : c.blocks;
    room -= blocks.length;
    final List<Map<String, Object?>> hides = c.hides.length > room
        ? c.hides.sublist(0, room)
        : c.hides;
    final int truncated =
        (c.allows.length - allows.length) +
        (c.blocks.length - blocks.length) +
        (c.hides.length - hides.length);
    return IosSingleList(
      <Map<String, Object?>>[...blocks, ...allows, ...hides, ...exceptions],
      truncated: truncated,
      skipped: c.skipped,
    );
  }

  /// `^[^:]+://+([^:/]+\.)?HOST[/:?]` as the converter writes a host block.
  static final RegExp _hostOnly = RegExp(
    r'^\^\[\^:\]\+://\+\(\[\^:/\]\+\\\.\)\?([a-z0-9\\.-]+)\[/:\?\]$',
  );

  /// True when the last character of [pattern] is an unescaped `$`.
  static bool _endsAnchored(String pattern) {
    if (!pattern.endsWith(r'$')) {
      return false;
    }
    int slashes = 0;
    for (int i = pattern.length - 2; i >= 0 && pattern[i] == r'\'; i--) {
      slashes++;
    }
    return slashes.isEven;
  }

  /// Android's matcher accepts a rule only when the pattern matches the whole
  /// address (`Matcher.matches`), while WebKit searches inside it. This turns
  /// a pattern written for WebKit into one that means the same on Android.
  static String androidFilter(String urlFilter) {
    final String head = urlFilter.startsWith('^') ? '' : '.*';
    final String tail = _endsAnchored(urlFilter) ? '' : '.*';
    return '$head$urlFilter$tail';
  }

  /// Page-address prefixes at which a per-site exception applies. Android
  /// compares these with the start of the page address, so a host and its
  /// `www.` form are listed for both schemes, followed by a path separator or
  /// a port, which keeps `example.com.evil.net` out.
  static List<String> topUrlsFor(Iterable<String> hosts) => <String>[
    for (final String host in (hosts.toSet().toList()..sort()))
      for (final String scheme in const <String>['https', 'http'])
        for (final String prefix in <String>[host, 'www.$host'])
          for (final String end in const <String>['/', ':'])
            '$scheme://$prefix$end',
  ];

  /// Starts the url-filter of a rule the patched plugin reads as a host list
  /// (`H`) or a prefiltered pattern list (`P`); see `UrlMatcher.java` in
  /// `third_party/flutter_inappwebview_android` (D-115, patch 3).
  static const String filterMark = '\u0001';
  static const String hostListKind = 'H';
  static const String patternListKind = 'P';
  static const String recordSeparator = '\u001e';
  static const String unitSeparator = '\u001f';

  static const String _standardHostAnchor = r'^[^:]+://+([^:/]+\.)?';

  /// A string every address [pattern] can match must contain (compared in
  /// lower case), or '' when none can be promised. The patched plugin skips
  /// the expression for an address that lacks it, so a wrong answer here would
  /// let ads through: it errs towards '' (a pattern with a group or an
  /// alternative promises nothing), drops a character that a quantifier made
  /// optional, and counts only runs of plain characters of three or more.
  static String requiredLiteral(String pattern) {
    final String p = pattern.startsWith(_standardHostAnchor)
        ? pattern.substring(_standardHostAnchor.length)
        : pattern;
    if (p.contains('|') || p.contains('(')) {
      return '';
    }
    final RegExp plainEscape = RegExp(r'[^A-Za-z0-9]');
    String best = '';
    final StringBuffer run = StringBuffer();
    bool lastWasLiteral = false;
    void flush() {
      final String text = run.toString();
      if (text.length > best.length) {
        best = text;
      }
      run.clear();
      lastWasLiteral = false;
    }

    int i = 0;
    while (i < p.length) {
      final String c = p[i];
      if (c == r'\') {
        if (i + 1 >= p.length) {
          flush();
          break;
        }
        final String n = p[i + 1];
        if (plainEscape.hasMatch(n)) {
          run.write(n);
          lastWasLiteral = true;
        } else {
          // \d, \w, \b and the like are not literal text.
          flush();
        }
        i += 2;
        continue;
      }
      if (c == '*' || c == '?' || c == '{') {
        if (lastWasLiteral && run.isNotEmpty) {
          final String text = run.toString();
          run
            ..clear()
            ..write(text.substring(0, text.length - 1));
        }
        flush();
        if (c == '{') {
          final int close = p.indexOf('}', i);
          i = close < 0 ? p.length : close + 1;
        } else {
          i++;
        }
        continue;
      }
      if (c == '+') {
        // The character before it is required, but a run cannot go on past it.
        flush();
        i++;
        continue;
      }
      if (c == '[') {
        flush();
        int j = i + 1;
        while (j < p.length && p[j] != ']') {
          j += p[j] == r'\' ? 2 : 1;
        }
        i = j + 1;
        continue;
      }
      if (c == '.' || c == '^' || c == '\$' || c == ')' || c == '}') {
        flush();
        i++;
        continue;
      }
      run.write(c);
      lastWasLiteral = true;
      i++;
    }
    flush();
    return best.length >= 3 ? best.toLowerCase() : '';
  }

  /// True when Dart (and so Java, for this subset) can compile [pattern].
  static bool _compiles(String pattern) {
    try {
      RegExp(pattern);
      return true;
    } on FormatException {
      return false;
    }
  }

  static String _shapeKey(NetworkRule rule) =>
      jsonEncode(<Object?>[rule.types, rule.party.index]);

  /// Block rules for Android's web view, merged into few entries: hosts in
  /// groups of [hostsPerEntry], other patterns in groups of [pathsPerEntry],
  /// each group sharing the same types and party.
  ///
  /// The plugin stops checking at the first rule whose pattern matches but
  /// whose other conditions fail, so host groups (the rules that matter most)
  /// come first and path groups last, unconditional before conditional.
  /// It also compares `if-domain` and `unless-domain` with the address being
  /// requested, not with the page, so rules that carry them cannot be
  /// expressed and are left out (counted in `skipped`, as are patterns that
  /// do not compile). Per-site exceptions become `unless-top-url` on every
  /// entry. Entries beyond [maxEntries] are cut and counted.
  static AndroidRuleSet compileAndroid(
    List<BlocklistRule> rules, {
    int maxEntries = androidEntryCap,
    int hostsPerEntry = androidHostsPerEntry,
    int pathsPerEntry = androidPathsPerEntry,
    Iterable<String> exceptionHosts = const <String>[],
  }) {
    final List<String> exceptionUrls = topUrlsFor(exceptionHosts);
    final Map<String, List<String>> hostGroups = <String, List<String>>{};
    final Map<String, List<String>> pathGroups = <String, List<String>>{};
    final Map<String, NetworkRule> shapes = <String, NetworkRule>{};
    int droppedAllows = 0;
    int skipped = 0;
    for (final BlocklistRule rule in rules) {
      switch (rule) {
        case AllowRule():
          droppedAllows++;
        case BlockRule()
            when rule.ifDomains.isNotEmpty || rule.unlessDomains.isNotEmpty:
          skipped++;
        case BlockRule() when _popupOnly(rule):
          skipped++;
        case BlockRule():
          final BlockRule plain = BlockRule(
            urlFilter: rule.urlFilter,
            types: typesWithoutPopup(rule.types),
            party: rule.party,
          );
          final String key = _shapeKey(plain);
          final RegExpMatch? host = _hostOnly.firstMatch(rule.urlFilter);
          if (host != null) {
            hostGroups
                .putIfAbsent(key, () => <String>[])
                .add(host.group(1)!.replaceAll(r'\', ''));
            shapes.putIfAbsent(key, () => plain);
          } else if (_compiles(androidFilter(rule.urlFilter))) {
            pathGroups
                .putIfAbsent(key, () => <String>[])
                .add(
                  '${requiredLiteral(rule.urlFilter)}$unitSeparator'
                  '${androidFilter(rule.urlFilter)}',
                );
            shapes.putIfAbsent(key, () => plain);
          } else {
            skipped++;
          }
        case HideRule():
          // Element hiding on Android goes through CosmeticFilter.
          break;
      }
    }

    bool plain(String key) =>
        shapes[key]!.types.isEmpty && shapes[key]!.party == RuleParty.any;

    Map<String, Object?> entry(String key, String filter) {
      final NetworkRule shape = shapes[key]!;
      return <String, Object?>{
        'trigger': <String, Object?>{
          'url-filter': filter,
          if (shape.types.isNotEmpty) 'resource-type': shape.types,
          if (shape.party != RuleParty.any)
            'load-type': <String>[
              shape.party == RuleParty.third ? 'third-party' : 'first-party',
            ],
          if (exceptionUrls.isNotEmpty) 'unless-top-url': exceptionUrls,
        },
        'action': <String, Object?>{'type': 'block'},
      };
    }

    List<Map<String, Object?>> merge(
      Map<String, List<String>> groups,
      int per,
      String Function(List<String>) join, {
      required bool plainOnes,
    }) {
      final List<Map<String, Object?>> out = <Map<String, Object?>>[];
      for (final MapEntry<String, List<String>> g in groups.entries) {
        if (plain(g.key) != plainOnes) {
          continue;
        }
        for (int i = 0; i < g.value.length; i += per) {
          final int end = i + per > g.value.length ? g.value.length : i + per;
          out.add(entry(g.key, join(g.value.sublist(i, end))));
        }
      }
      return out;
    }

    String joinHosts(List<String> hosts) =>
        '$filterMark$hostListKind${hosts.join(',')}';
    String joinPaths(List<String> records) =>
        '$filterMark$patternListKind${records.join(recordSeparator)}';

    final List<Map<String, Object?>> all = <Map<String, Object?>>[
      ...merge(hostGroups, hostsPerEntry, joinHosts, plainOnes: true),
      ...merge(hostGroups, hostsPerEntry, joinHosts, plainOnes: false),
      ...merge(pathGroups, pathsPerEntry, joinPaths, plainOnes: true),
      ...merge(pathGroups, pathsPerEntry, joinPaths, plainOnes: false),
    ];
    final int truncated = all.length > maxEntries ? all.length - maxEntries : 0;
    return AndroidRuleSet(
      truncated == 0 ? all : all.sublist(0, maxEntries),
      droppedAllows: droppedAllows,
      truncated: truncated,
      skipped: skipped,
    );
  }
}
