import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tahorbrowser/core/contracts/pdf_viewer.dart';
import 'package:tahorbrowser/core/providers/tabs_provider.dart';
import 'package:tahorbrowser/platform/common/pdfrx_pdf_renderer.dart';
import 'package:tahorbrowser/platform/platform_factory.dart';
import 'package:tahorbrowser/screens/pdf_screen.dart';

import 'support/fixtures.dart';
import 'support/test_app.dart';

/// The PDF engine (PDFium through pdfrx) and the viewer, on a real device.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late FixtureServer server;
  late PlatformServices platform;

  setUpAll(() async {
    server = await FixtureServer.start();
    platform = await LiveApp.platformServices();
  });

  tearDownAll(() => server.close());

  setUp(() => LiveApp.resetStorage(platform));

  testWidgets('the engine opens a PDF and draws its pages', (
    WidgetTester tester,
  ) async {
    const PdfrxPdfRenderer renderer = PdfrxPdfRenderer();
    final PdfDocumentSession session = (await tester
        .runAsync<PdfDocumentSession>(
          () => renderer.openBytes(Fixtures.pdf(pages: 3)),
        ))!;
    try {
      expect(session.pageCount, 3);
      final ({double width, double height}) size = (await tester
          .runAsync<({double width, double height})>(
            () => session.pageSize(0),
          ))!;
      expect(size.width, 612);
      expect(size.height, 792);

      final RenderedPdfPage page = (await tester.runAsync<RenderedPdfPage?>(
        () => session.renderPage(1, pixelWidth: 306),
      ))!;
      expect(page.width, 306);
      expect(page.height, 396);
      expect(page.bgra, hasLength(306 * 396 * 4));

      // The page is white paper with a black square: both must be there.
      int pixel(int x, int y) {
        final int i = (y * page.width + x) * 4;
        return page.bgra[i] + page.bgra[i + 1] + page.bgra[i + 2];
      }

      // 150, 150 points from the bottom left is inside the square; the top
      // left corner is paper. Half scale, and the image's y runs downwards.
      expect(pixel(75, 396 - 75), 0, reason: 'inside the black square');
      expect(pixel(5, 5), 3 * 255, reason: 'blank paper');
    } finally {
      await tester.runAsync(session.dispose);
    }
  });

  testWidgets('bytes that are not a PDF are refused as invalid', (
    WidgetTester tester,
  ) async {
    final PdfOpenFailure? failure = await tester.runAsync<PdfOpenFailure?>(
      () async {
        try {
          await const PdfrxPdfRenderer().openBytes(
            Uint8List.fromList(utf8.encode('not a pdf at all')),
          );
        } on PdfOpenException catch (e) {
          return e.failure;
        }
        return null;
      },
    );
    expect(failure, PdfOpenFailure.invalid);
  });

  testWidgets('an address ending in .pdf opens the viewer, not the page', (
    WidgetTester tester,
  ) async {
    final LiveApp app = await LiveApp.launch(tester, platform: platform);
    final TabsProvider tabs = app.deps.tabs;
    try {
      tabs.navigate(server.uri('/doc.pdf').toString());
      await pumpUntil(
        tester,
        () => find.byType(PdfScreen).evaluate().isNotEmpty,
        what: 'the PDF viewer',
      );
      await pumpUntil(
        tester,
        () => find.text('1 of 3').evaluate().isNotEmpty,
        what: 'the viewer to show its page indicator',
      );
      await pumpUntil(
        tester,
        () => find.byType(RawImage).evaluate().isNotEmpty,
        what: 'a page to be drawn',
      );
      // Only the viewer asked for the file; the web view did not load it.
      expect(
        server.requested.where((String p) => p == '/doc.pdf'),
        hasLength(1),
      );
    } finally {
      await app.shutDown(tester);
    }
  });
}
