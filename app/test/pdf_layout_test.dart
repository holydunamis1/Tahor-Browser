import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/utils/pdf_layout.dart';

void main() {
  // Three pages 100 wide: 100, 200 and 50 tall, shown 200 wide with a gap
  // of 10, so 200, 400 and 100 tall.
  PdfLayout layout() => PdfLayout(
    sizes: const <({double width, double height})>[
      (width: 100, height: 100),
      (width: 100, height: 200),
      (width: 100, height: 50),
    ],
    width: 200,
    gap: 10,
  );

  group('layout', () {
    test('every page is as wide as the column and as tall as its shape', () {
      final PdfLayout l = layout();
      expect(l.pageCount, 3);
      expect(
        <double>[l.heightOf(0), l.heightOf(1), l.heightOf(2)],
        <double>[200, 400, 100],
      );
      expect(<double>[l.top(0), l.top(1), l.top(2)], <double>[0, 210, 620]);
      expect(l.totalHeight, 720);
    });

    test('no pages is an empty column', () {
      final PdfLayout l = PdfLayout(
        sizes: const <({double width, double height})>[],
        width: 200,
      );
      expect(l.totalHeight, 0);
      expect(l.visible(0, 500), isNull);
      expect(l.pageAt(10), 0);
    });

    test('a page with no size does not break the layout', () {
      final PdfLayout l = PdfLayout(
        sizes: const <({double width, double height})>[(width: 0, height: 0)],
        width: 200,
      );
      expect(l.heightOf(0), 200);
    });
  });

  group('visible pages', () {
    test('the pages the band touches', () {
      final PdfLayout l = layout();
      expect(l.visible(0, 100), (first: 0, last: 0));
      expect(l.visible(150, 300), (first: 0, last: 1));
      expect(l.visible(0, 720), (first: 0, last: 2));
      expect(l.visible(630, 700), (first: 2, last: 2));
    });

    test('a band in a gap shows its neighbours once a margin is added', () {
      final PdfLayout l = layout();
      expect(l.visible(202, 208, margin: 10), (first: 0, last: 1));
    });

    test('a band in a gap with no margin still names the nearest page', () {
      final PdfLayout l = layout();
      expect(l.visible(202, 208), (first: 0, last: 0));
    });

    test('the margin brings pages in early', () {
      final PdfLayout l = layout();
      expect(l.visible(0, 100, margin: 120), (first: 0, last: 1));
    });

    test('past either end the nearest page is kept', () {
      final PdfLayout l = layout();
      expect(l.visible(5000, 6000), (first: 2, last: 2));
      expect(l.visible(-900, -800), (first: 0, last: 0));
    });
  });

  group('current page', () {
    test('the page holding the point, or the one before a gap', () {
      final PdfLayout l = layout();
      expect(l.pageAt(0), 0);
      expect(l.pageAt(205), 0);
      expect(l.pageAt(210), 1);
      expect(l.pageAt(700), 2);
      expect(l.pageAt(-50), 0);
      expect(l.pageAt(9999), 2);
    });
  });

  group('render width', () {
    test('follows the screen and rounds the zoom up to 1, 2 or 4', () {
      int w(double scale) => pdfRenderWidth(
        viewWidth: 400,
        devicePixelRatio: 2,
        scale: scale,
        maxPixels: 100000,
      );
      expect(w(1), 800);
      expect(w(1.25), 800);
      expect(w(1.3), 1600);
      expect(w(2.5), 1600);
      expect(w(2.6), 3200);
      expect(w(4), 3200);
    });

    test('never passes the memory limit, never below a small floor', () {
      expect(
        pdfRenderWidth(viewWidth: 1000, devicePixelRatio: 3, scale: 4),
        2048,
      );
      expect(pdfRenderWidth(viewWidth: 1, devicePixelRatio: 1, scale: 1), 64);
    });
  });
}
