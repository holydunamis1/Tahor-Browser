import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import '../../core/contracts/pdf_viewer.dart';

/// [PdfRenderer] over `pdfrx`'s engine (PDFium). Only the rendering API is
/// used; the PDF screen draws the pages itself.
class PdfrxPdfRenderer implements PdfRenderer {
  const PdfrxPdfRenderer();

  @override
  Future<PdfDocumentSession> open(String filePath, {String? password}) => _open(
    (String? p) => PdfDocument.openFile(
      filePath,
      // Asked only if the file needs one; giving it once means a wrong
      // password fails instead of asking forever.
      passwordProvider: createSimplePasswordProvider(p),
      firstAttemptByEmptyPassword: p == null,
    ),
    password,
  );

  @override
  Future<PdfDocumentSession> openBytes(Uint8List bytes, {String? password}) =>
      _open(
        (String? p) => PdfDocument.openData(
          bytes,
          passwordProvider: createSimplePasswordProvider(p),
          firstAttemptByEmptyPassword: p == null,
          sourceName: 'page.pdf',
        ),
        password,
      );

  Future<PdfDocumentSession> _open(
    Future<PdfDocument> Function(String? password) opener,
    String? password,
  ) async {
    // Safe to call again: it does nothing once initialized.
    await pdfrxFlutterInitialize();
    try {
      return _PdfrxSession(await opener(password));
    } on PdfPasswordException catch (e) {
      throw PdfOpenException(PdfOpenFailure.needsPassword, e.message);
    } on PdfException catch (e) {
      throw PdfOpenException(PdfOpenFailure.invalid, e.message);
    }
  }
}

class _PdfrxSession implements PdfDocumentSession {
  _PdfrxSession(this._document);

  final PdfDocument _document;

  @override
  int get pageCount => _document.pages.length;

  @override
  Future<({double width, double height})> pageSize(int index) async {
    final PdfPage page = _document.pages[index];
    return (width: page.width, height: page.height);
  }

  @override
  Future<RenderedPdfPage?> renderPage(
    int index, {
    required int pixelWidth,
  }) async {
    final PdfPage page = _document.pages[index];
    final int height = (pixelWidth * page.height / page.width).round();
    final PdfImage? image = await page.render(
      fullWidth: pixelWidth.toDouble(),
      fullHeight: height.toDouble(),
      width: pixelWidth,
      height: height,
    );
    if (image == null) {
      return null;
    }
    try {
      // The pixels belong to the image, which is disposed below.
      return RenderedPdfPage(
        width: image.width,
        height: image.height,
        bgra: Uint8List.fromList(image.pixels),
      );
    } finally {
      image.dispose();
    }
  }

  @override
  Future<void> dispose() => _document.dispose();
}
