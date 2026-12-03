# Patches to flutter_inappwebview_android 1.2.0-beta.3

This directory is a copy of the `flutter_inappwebview_android` package at the
tag `v6.2.0-beta.3` of https://github.com/pichillilorenzo/flutter_inappwebview
(Apache License 2.0, see `LICENSE`), without its `example` and `test`
directories. `app/pubspec.yaml` points at it with a `dependency_overrides`
path, which `tool/ci_checks.sh` allows for this package only. Decision D-115.

Every change is marked `TAHOR PATCH n` in the source.

## Patch 1: no network request to find a resource's type

File: `android/src/main/java/.../content_blocker/ContentBlockerHandler.java`,
method `getResourceTypeFromUrl`.

Upstream called `Util.makeHttpRequest(url, "HEAD", ...)` for every URL it
checked, before looking at any rule, to read the `Content-Type`. Effects found
on an emulator with a loopback server: every request reached the server twice
(a HEAD and the real GET), including requests to hosts the list blocks, and a
page of 100 images took 3.3 times as long to load with the rules on. For a
privacy browser that is not acceptable.

The type now comes from the request: main frame is `document`; otherwise the
file extension of the path; otherwise the `Accept` header (`image/` or
`text/css`); otherwise `raw`. A script or stylesheet without an extension is
therefore `raw`, and a rule restricted to `script` will not match it. Rules
with no type restriction (all but about 4% of the list) are unaffected.
`tool/ci_checks.sh` fails if the HEAD request comes back.

## Patch 2: a rule that does not apply no longer ends the check

Same file, `checkUrl`. Upstream returned (allowing the request) as soon as one
rule matched the address but failed its resource-type or load-type condition,
so every rule after it was skipped. It now continues with the next rule.

## Patch 3: matching without testing every rule's regular expression

Files: new `content_blocker/UrlMatcher.java`, and small changes in
`ContentBlockerTrigger.java` and `ContentBlockerHandler.java`.

Upstream tried the regular expression of every rule against every request, in
turn. With the real list (503 entries after merging) a page of 100 resources
took 2.6 times as long to load on the emulator with the rules on, and the cost
grew in step with the number of entries (about 60 microseconds per entry per
request). Matching a list of expressions cannot meet a limit of 15% at that
size.

`UrlMatcher` answers the same question, "does this rule's `url-filter` match
this address?", from the url-filter string, which is one of:

- a plain regular expression, matched against the whole address (unchanged);
- `\u0001H` followed by hosts separated by commas: matches an address whose host
  is one of them or a subdomain of one, from a hash set;
- `\u0001P` followed by records separated by `\u001e`, each `literal \u001f
  expression`: the expression is tried only when the lower-case address contains
  the literal, which `ContentRuleCompiler.requiredLiteral` (Dart) promises every
  address the expression can match contains; it is compiled the first time it is
  needed.

The app writes the second and third forms (`ContentRuleCompiler.compileAndroid`),
so the plugin's own Dart classes carry them in the `url-filter` field with no
change to them. Checked before it was used: the old per-rule check and the new
one agreed on every one of about 11,100 addresses (witnesses for 6,000 path
rules and 1,600 host rules, plus decoys) except that the new one also matches a
bare `https://host` and `https://user@host/`, which the old expressions missed.

## Upgrading

When `flutter_inappwebview` is upgraded, copy the new package over this
directory, re-apply both patches (search for `TAHOR PATCH`), run the
integration workflow, and check whether upstream has fixed either problem, in
which case remove the override from `app/pubspec.yaml`.
