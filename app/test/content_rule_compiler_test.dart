import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/blocklist/content_rule_compiler.dart';
import 'package:tahorbrowser/core/models/blocklist_rule.dart';

List<Map<String, Object?>> decode(String list) =>
    (jsonDecode(list) as List<Object?>).cast<Map<String, Object?>>();

BlockRule block(String filter, {RuleParty party = RuleParty.any}) =>
    BlockRule(urlFilter: filter, party: party);

String hostRule(String host) =>
    '^[^:]+://+([^:/]+\\.)?${host.replaceAll('.', '\\.')}[/:?]';

void main() {
  group('cache key', () {
    test('is the same for the same inputs in any order', () {
      expect(
        ContentRuleCompiler.cacheKey(3, <String>['b.com', 'a.com']),
        ContentRuleCompiler.cacheKey(3, <String>['a.com', 'b.com', 'a.com']),
      );
    });

    test('changes with the version and with the exceptions', () {
      final String base = ContentRuleCompiler.cacheKey(3, <String>['a.com']);
      expect(ContentRuleCompiler.cacheKey(4, <String>['a.com']), isNot(base));
      expect(ContentRuleCompiler.cacheKey(3, <String>['b.com']), isNot(base));
      expect(ContentRuleCompiler.cacheKey(3, <String>[]), isNot(base));
    });
  });

  group('iPhone', () {
    test('a block rule keeps its conditions in WebKit spelling', () {
      final IosRuleLists out = ContentRuleCompiler.compileIos(<BlocklistRule>[
        const BlockRule(
          urlFilter: r'ads\.x',
          types: <String>['script', 'image'],
          party: RuleParty.third,
          ifDomains: <String>['a.com'],
        ),
      ]);
      expect(decode(out.lists.single), <Map<String, Object?>>[
        <String, Object?>{
          'trigger': <String, Object?>{
            'url-filter': r'ads\.x',
            'resource-type': <String>['script', 'image'],
            'load-type': <String>['third-party'],
            'if-domain': <String>['*a.com'],
          },
          'action': <String, Object?>{'type': 'block'},
        },
      ]);
      expect(out.ruleCount, 1);
    });

    test('a first-party rule and an unless-domain rule', () {
      final List<Map<String, Object?>> rules = decode(
        ContentRuleCompiler.compileIos(<BlocklistRule>[
          const BlockRule(
            urlFilter: 'x.y',
            party: RuleParty.first,
            unlessDomains: <String>['ok.com'],
          ),
        ]).lists.single,
      );
      final Map<String, Object?> trigger =
          rules.single['trigger']! as Map<String, Object?>;
      expect(trigger['load-type'], <String>['first-party']);
      expect(trigger['unless-domain'], <String>['*ok.com']);
      expect(trigger.containsKey('if-domain'), isFalse);
    });

    test('exceptions follow the blocks in the same list', () {
      final List<Map<String, Object?>> rules = decode(
        ContentRuleCompiler.compileIos(<BlocklistRule>[
          block('a.b'),
          const AllowRule(urlFilter: 'good.b'),
          block('c.d'),
        ]).lists.single,
      );
      expect(
        rules.map((Map<String, Object?> r) => (r['action']! as Map)['type']),
        <Object?>['block', 'block', 'ignore-previous-rules'],
      );
    });

    test(
      'element hiding is a css-display-none rule, scoped when it has domains',
      () {
        final List<Map<String, Object?>> rules = decode(
          ContentRuleCompiler.compileIos(<BlocklistRule>[
            const HideRule(selector: '.ad'),
            const HideRule(selector: '.promo', domains: <String>['a.com']),
          ]).lists.single,
        );
        expect(rules[0]['action'], <String, Object?>{
          'type': 'css-display-none',
          'selector': '.ad',
        });
        expect(rules[0]['trigger'], <String, Object?>{'url-filter': '.*'});
        expect(
          (rules[1]['trigger']! as Map<String, Object?>)['if-domain'],
          <String>['*a.com'],
        );
      },
    );

    test('per-site exceptions are appended to every list', () {
      final IosRuleLists out = ContentRuleCompiler.compileIos(
        <BlocklistRule>[block('a.b'), const HideRule(selector: '.x')],
        exceptionHosts: <String>['site.com'],
      );
      expect(out.lists.length, 2);
      for (final String list in out.lists) {
        final Map<String, Object?> last = decode(list).last;
        expect(last['action'], <String, Object?>{
          'type': 'ignore-previous-rules',
        });
        expect(
          (last['trigger']! as Map<String, Object?>)['if-domain'],
          <String>['*site.com'],
        );
      }
    });

    test('a rule with both domain lists is left out and counted', () {
      final IosRuleLists out = ContentRuleCompiler.compileIos(<BlocklistRule>[
        const BlockRule(
          urlFilter: 'x.y',
          ifDomains: <String>['a.com'],
          unlessDomains: <String>['b.com'],
        ),
        block('ok.ok'),
      ]);
      expect(out.skipped, 1);
      expect(out.ruleCount, 1);
    });

    test('lists never exceed the limit, and exceptions stay in each', () {
      final List<BlocklistRule> rules = <BlocklistRule>[
        for (int i = 0; i < 7; i++) block('b$i.x'),
        const AllowRule(urlFilter: 'good.x'),
      ];
      final IosRuleLists out = ContentRuleCompiler.compileIos(
        rules,
        listLimit: 4,
      );
      // Room for one exception per list leaves three blocks in each.
      expect(out.lists.length, 3);
      for (final String list in out.lists) {
        final List<Map<String, Object?>> l = decode(list);
        expect(l.length, lessThanOrEqualTo(4));
        expect((l.last['action']! as Map)['type'], 'ignore-previous-rules');
      }
      expect(out.ruleCount, 7);
    });

    test('allow rules beyond a quarter of a list are dropped', () {
      final IosRuleLists out = ContentRuleCompiler.compileIos(<BlocklistRule>[
        block('a.b'),
        for (int i = 0; i < 6; i++) AllowRule(urlFilter: 'g$i.x'),
      ], listLimit: 8);
      expect(out.skipped, 4);
      expect(decode(out.lists.single).length, 3);
    });

    test('the output is the same every time', () {
      final List<BlocklistRule> rules = <BlocklistRule>[
        block('a.b'),
        block('c.d'),
      ];
      expect(
        ContentRuleCompiler.compileIos(rules).lists,
        ContentRuleCompiler.compileIos(rules).lists,
      );
    });

    test('no rules give no lists', () {
      expect(ContentRuleCompiler.compileIos(<BlocklistRule>[]).lists, isEmpty);
    });
  });

  group('Android', () {
    Map<String, Object?> trigger(Map<String, Object?> entry) =>
        entry['trigger']! as Map<String, Object?>;
    String filterOf(Map<String, Object?> entry) =>
        trigger(entry)['url-filter']! as String;

    /// How Android's matcher reads a pattern: it must match the whole address.
    bool matchesWhole(String filter, String url) =>
        RegExp('^(?:$filter)\$', caseSensitive: false).hasMatch(url);

    test('host blocks with the same conditions become one pattern', () {
      final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
        <BlocklistRule>[
          block(hostRule('a.com')),
          block(hostRule('b.org')),
          block(hostRule('c.net')),
        ],
      );
      expect(out.entries.length, 1);
      expect(filterOf(out.entries.single), contains(r'(a\.com|b\.org|c\.net)'));
    });

    test('the merged pattern matches whole addresses on the hosts only', () {
      final String filter = filterOf(
        ContentRuleCompiler.compileAndroid(<BlocklistRule>[
          block(hostRule('a.com')),
          block(hostRule('b.org')),
        ]).entries.single,
      );
      expect(matchesWhole(filter, 'https://a.com/x'), isTrue);
      expect(matchesWhole(filter, 'https://sub.b.org/x?y=1'), isTrue);
      expect(matchesWhole(filter, 'http://a.com:8080/x.js'), isTrue);
      expect(matchesWhole(filter, 'https://a.com'), isFalse);
      expect(matchesWhole(filter, 'https://a.com.evil.net/x'), isFalse);
      expect(matchesWhole(filter, 'https://nota.com/x'), isFalse);
      expect(matchesWhole(filter, 'https://c.com/x'), isFalse);
    });

    test('a pattern ending at the host separator still matches the rest', () {
      // The converter's pattern stops at the separator; Android needs it to
      // run to the end of the address.
      expect(
        ContentRuleCompiler.androidFilter(hostRule('a.com')).endsWith('.*'),
        isTrue,
      );
    });

    group('whole-address patterns', () {
      test('an unanchored pattern is allowed anything either side', () {
        expect(
          ContentRuleCompiler.androidFilter('-ad-sidebar\\.'),
          '.*-ad-sidebar\\..*',
        );
      });

      test('an anchored start is kept and only the end is opened', () {
        expect(
          ContentRuleCompiler.androidFilter('^https://a/'),
          '^https://a/.*',
        );
      });

      test('an end anchor is kept', () {
        expect(ContentRuleCompiler.androidFilter(r'\.swf$'), r'.*\.swf$');
      });

      test('an escaped dollar is not an end anchor', () {
        expect(ContentRuleCompiler.androidFilter(r'a\$'), r'.*a\$.*');
        expect(ContentRuleCompiler.androidFilter(r'a\\$'), r'.*a\\$');
      });

      test('a path rule matches inside an address, as it does on WebKit', () {
        final String filter = filterOf(
          ContentRuleCompiler.compileAndroid(<BlocklistRule>[
            block('-ad-sidebar\\.'),
          ]).entries.single,
        );
        expect(
          matchesWhole(filter, 'https://x.com/img/a-ad-sidebar.png'),
          isTrue,
        );
        expect(matchesWhole(filter, 'https://x.com/img/a.png'), isFalse);
      });
    });

    test('path rules with the same conditions share an entry', () {
      final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
        <BlocklistRule>[block('/ads/'), block('/banner/'), block('/promo/')],
      );
      expect(out.entries.length, 1);
      final String filter = filterOf(out.entries.single);
      expect(matchesWhole(filter, 'https://x.com/ads/1.js'), isTrue);
      expect(matchesWhole(filter, 'https://x.com/promo/1.js'), isTrue);
      expect(matchesWhole(filter, 'https://x.com/news/1.js'), isFalse);
    });

    test('different conditions are kept apart', () {
      final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
        <BlocklistRule>[
          block(hostRule('a.com')),
          block(hostRule('b.org'), party: RuleParty.third),
        ],
      );
      expect(out.entries.length, 2);
      expect(trigger(out.entries[0]).containsKey('load-type'), isFalse);
      expect(trigger(out.entries[1])['load-type'], <String>['third-party']);
    });

    test('resource types are carried over', () {
      final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
        <BlocklistRule>[
          const BlockRule(urlFilter: '/x.js', types: <String>['script']),
        ],
      );
      expect(trigger(out.entries.single)['resource-type'], <String>['script']);
    });

    test(
      'host groups come first, then paths; no conditions before conditions',
      () {
        final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
          <BlocklistRule>[
            block('/path-plain/'),
            block('/path-third/', party: RuleParty.third),
            block(hostRule('third.com'), party: RuleParty.third),
            block(hostRule('plain.com')),
          ],
        );
        final List<String> order = <String>[
          for (final Map<String, Object?> e in out.entries)
            filterOf(e).contains(r'plain\.com')
                ? 'host-plain'
                : filterOf(e).contains(r'third\.com')
                ? 'host-third'
                : filterOf(e).contains('path-plain')
                ? 'path-plain'
                : 'path-third',
        ];
        expect(order, <String>[
          'host-plain',
          'host-third',
          'path-plain',
          'path-third',
        ]);
      },
    );

    test('a long group is split into entries of the given size', () {
      final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
        <BlocklistRule>[for (int i = 0; i < 5; i++) block(hostRule('h$i.com'))],
        hostsPerEntry: 2,
      );
      expect(out.entries.length, 3);
    });

    test('exceptions are dropped and counted; hiding is left to the cosmetic filter', () {
      final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
        <BlocklistRule>[
          block(hostRule('a.com')),
          const AllowRule(urlFilter: 'good.x'),
          const AllowRule(urlFilter: 'good2.x'),
          const HideRule(selector: '.x'),
        ],
      );
      expect(out.droppedAllows, 2);
      expect(out.entries.length, 1);
    });

    test('the entry cap is a hard limit and the excess is counted', () {
      final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
        <BlocklistRule>[for (int i = 0; i < 10; i++) block('/p$i/xyz')],
        maxEntries: 4,
        pathsPerEntry: 1,
      );
      expect(out.entries.length, 4);
      expect(out.truncated, 6);
    });

    test('rules scoped to pages are skipped, because Android reads them as request hosts', () {
      final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
        <BlocklistRule>[
          const BlockRule(urlFilter: 'x.y', ifDomains: <String>['a.com']),
          const BlockRule(urlFilter: 'x.z', unlessDomains: <String>['b.com']),
          const BlockRule(
            urlFilter: 'x.w',
            ifDomains: <String>['a.com'],
            unlessDomains: <String>['b.com'],
          ),
        ],
      );
      expect(out.skipped, 3);
      expect(out.entries, isEmpty);
    });

    group('popups', () {
      test(
        'a popup-only rule is left out, because the plugin cannot say popup',
        () {
          final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
            <BlocklistRule>[
              const BlockRule(urlFilter: '/pop/', types: <String>['popup']),
            ],
          );
          expect(out.entries, isEmpty);
          expect(out.skipped, 1);
        },
      );

      test('popup is removed from a rule that has other types', () {
        final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
          <BlocklistRule>[
            const BlockRule(
              urlFilter: '/x/',
              types: <String>['script', 'popup'],
            ),
          ],
        );
        expect(trigger(out.entries.single)['resource-type'], <String>[
          'script',
        ]);
      });
    });

    test('a pattern that does not compile is skipped, not passed on', () {
      final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
        <BlocklistRule>[block('(unclosed'), block('/fine/')],
      );
      expect(out.skipped, 1);
      expect(out.entries.length, 1);
      expect(filterOf(out.entries.single), contains('fine'));
    });

    group('per-site exceptions', () {
      test('become unless-top-url on every entry, for both schemes, www and a port', () {
        final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
          <BlocklistRule>[block(hostRule('a.com')), block('/ads/')],
          exceptionHosts: <String>['example.com'],
        );
        expect(out.entries.length, 2);
        for (final Map<String, Object?> e in out.entries) {
          expect(trigger(e)['unless-top-url'], <String>[
            'https://example.com/',
            'https://example.com:',
            'https://www.example.com/',
            'https://www.example.com:',
            'http://example.com/',
            'http://example.com:',
            'http://www.example.com/',
            'http://www.example.com:',
          ]);
        }
      });

      test('a similar host does not share the exception', () {
        final List<String> urls = ContentRuleCompiler.topUrlsFor(<String>[
          'example.com',
        ]);
        expect(
          urls.any((String u) => 'https://example.com.evil.net/'.startsWith(u)),
          isFalse,
        );
      });

      test('without exceptions the key is absent', () {
        final AndroidRuleSet out = ContentRuleCompiler.compileAndroid(
          <BlocklistRule>[block(hostRule('a.com'))],
        );
        expect(
          trigger(out.entries.single).containsKey('unless-top-url'),
          isFalse,
        );
      });
    });

    test('no rules give no entries', () {
      expect(
        ContentRuleCompiler.compileAndroid(const <BlocklistRule>[]).entries,
        isEmpty,
      );
    });
  });

  group('iPhone, one list', () {
    Map<String, Object?> action(Map<String, Object?> e) =>
        e['action']! as Map<String, Object?>;
    String type(Map<String, Object?> e) => action(e)['type']! as String;

    final List<BlocklistRule> rules = <BlocklistRule>[
      const HideRule(selector: '.h1'),
      block('/b1/'),
      const AllowRule(urlFilter: '/a1/'),
      block('/b2/'),
      const HideRule(selector: '.h2'),
    ];

    test('is ordered blocks, allows, hiding, then per-site exceptions', () {
      final IosSingleList out = ContentRuleCompiler.compileIosSingle(
        rules,
        exceptionHosts: <String>['x.com'],
      );
      expect(out.entries.map(type).toList(), <String>[
        'block',
        'block',
        'ignore-previous-rules',
        'css-display-none',
        'css-display-none',
        'ignore-previous-rules',
      ]);
      expect(
        (out.entries.last['trigger']! as Map<String, Object?>)['if-domain'],
        <String>['*x.com'],
      );
      expect(out.truncated, 0);
    });

    test('over the limit, hiding goes first, and the cut is counted', () {
      final IosSingleList out = ContentRuleCompiler.compileIosSingle(
        rules,
        exceptionHosts: <String>['x.com'],
        limit: 5,
      );
      expect(out.entries.length, lessThanOrEqualTo(5));
      expect(out.truncated, greaterThan(0));
      expect(type(out.entries.last), 'ignore-previous-rules');
      expect(
        out.entries
            .where((Map<String, Object?> e) => type(e) == 'block')
            .length,
        2,
      );
    });

    test('a real-sized list stays under WebKit\'s own limit', () {
      final IosSingleList out = ContentRuleCompiler.compileIosSingle(
        <BlocklistRule>[for (int i = 0; i < 160000; i++) block('/p$i/')],
      );
      expect(out.entries.length, lessThan(ContentRuleCompiler.webKitHardLimit));
      expect(out.truncated, greaterThan(0));
    });

    test('popup-only rules are left out and popup is removed from others', () {
      final IosSingleList out = ContentRuleCompiler.compileIosSingle(
        <BlocklistRule>[
          const BlockRule(urlFilter: '/pop/', types: <String>['popup']),
          const BlockRule(urlFilter: '/x/', types: <String>['image', 'popup']),
        ],
      );
      expect(out.entries.length, 1);
      expect(out.skipped, 1);
      expect(
        (out.entries.single['trigger']!
            as Map<String, Object?>)['resource-type'],
        <String>['image'],
      );
    });

    test('no rules give an empty list', () {
      expect(
        ContentRuleCompiler.compileIosSingle(const <BlocklistRule>[]).entries,
        isEmpty,
      );
    });
  });
}
