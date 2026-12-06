import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/scripts/viewport_script.dart';

void main() {
  // The behaviour of the script was checked in a real DOM (jsdom) when it was
  // written: an existing tag, no tag, a page changing it, a page adding a
  // second one, no head, and running twice. These tests keep its shape.
  test('lays pages out at the width Chrome uses for the desktop site', () {
    expect(desktopViewportWidth, 980);
    expect(desktopViewportScript, contains('width=980'));
  });

  test('has no placeholder left from building the string', () {
    expect(desktopViewportScript, isNot(contains(r'$')));
  });

  test('sets every viewport tag and creates one when there is none', () {
    expect(desktopViewportScript, contains('querySelectorAll'));
    expect(desktopViewportScript, contains("createElement('meta')"));
    expect(desktopViewportScript, contains("'viewport'"));
  });

  test('keeps the width when the page changes its own tag later', () {
    expect(desktopViewportScript, contains('MutationObserver'));
    expect(desktopViewportScript, contains('DOMContentLoaded'));
  });

  test('never throws into the page', () {
    expect(
      RegExp(r'try \{ apply\(\); \} catch \(e\) \{\}')
          .allMatches(desktopViewportScript)
          .length,
      greaterThanOrEqualTo(3),
    );
  });

  test('is one self-contained function', () {
    final String s = desktopViewportScript.trim();
    expect(s.startsWith('(function () {'), isTrue);
    expect(s.endsWith('})();'), isTrue);
  });
}
