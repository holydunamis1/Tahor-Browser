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

## Upgrading

When `flutter_inappwebview` is upgraded, copy the new package over this
directory, re-apply both patches (search for `TAHOR PATCH`), run the
integration workflow, and check whether upstream has fixed either problem, in
which case remove the override from `app/pubspec.yaml`.
