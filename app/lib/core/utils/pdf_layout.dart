import 'dart:math' as math;

/// Where the pages of a PDF sit in one tall column, and which of them are on
/// screen. Pure arithmetic, so the viewer's behaviour can be tested without
/// rendering anything.
class PdfLayout {
  /// [sizes] are the pages' natural sizes. Every page is as wide as
  /// [width] and as tall as its shape needs; [gap] separates them.
  PdfLayout({
    required List<({double width, double height})> sizes,
    required this.width,
    this.gap = 12,
  }) : _tops = <double>[],
       _heights = <double>[] {
    double y = 0;
    for (final ({double width, double height}) size in sizes) {
      final double w = size.width <= 0 ? 1 : size.width;
      final double h = size.height <= 0 ? 1 : size.height;
      final double height = h * width / w;
      _tops.add(y);
      _heights.add(height);
      y += height + gap;
    }
    totalHeight = sizes.isEmpty ? 0 : y - gap;
  }

  final double width;
  final double gap;
  final List<double> _tops;
  final List<double> _heights;

  /// From the top of the first page to the bottom of the last.
  late final double totalHeight;

  int get pageCount => _tops.length;

  double top(int page) => _tops[page];
  double heightOf(int page) => _heights[page];

  /// The pages that touch the band from [from] to [to] (in the column's own
  /// coordinates), widened by [margin] on each side so a page is ready just
  /// before it scrolls in. Empty when there are no pages.
  ({int first, int last})? visible(
    double from,
    double to, {
    double margin = 0,
  }) {
    if (_tops.isEmpty) {
      return null;
    }
    final double a = from - margin;
    final double b = to + margin;
    int first = -1;
    int last = -1;
    for (int i = 0; i < _tops.length; i++) {
      final double pageTop = _tops[i];
      final double pageBottom = pageTop + _heights[i];
      if (pageBottom >= a && pageTop <= b) {
        first = first < 0 ? i : first;
        last = i;
      }
    }
    if (first < 0) {
      // Scrolled past either end: the nearest page.
      final int nearest = a > totalHeight ? _tops.length - 1 : 0;
      return (first: nearest, last: nearest);
    }
    return (first: first, last: last);
  }

  /// The page the person is on: the one holding [y], or the one before the
  /// gap that holds it.
  int pageAt(double y) {
    if (_tops.isEmpty) {
      return 0;
    }
    int found = 0;
    for (int i = 0; i < _tops.length; i++) {
      if (_tops[i] <= y) {
        found = i;
      } else {
        break;
      }
    }
    return found;
  }
}

/// How wide, in pixels, to render a page that is shown [viewWidth] logical
/// pixels wide at zoom [scale] on a screen of [devicePixelRatio]. The zoom is
/// rounded up to 1, 2 or 4 so a page is not rendered again for every small
/// pinch, and the width never passes [maxPixels], since a page image costs width x height x 4 bytes of memory.
int pdfRenderWidth({
  required double viewWidth,
  required double devicePixelRatio,
  required double scale,
  int maxPixels = 2048,
}) {
  final int bucket = scale <= 1.25 ? 1 : (scale <= 2.5 ? 2 : 4);
  final double pixels = viewWidth * devicePixelRatio * bucket;
  return math.min(maxPixels, math.max(64, pixels.round()));
}
