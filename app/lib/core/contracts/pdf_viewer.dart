import 'dart:typed_data';

/// One rendered page: BGRA8888 pixels, `width * height * 4` bytes.
class RenderedPdfPage {
  const RenderedPdfPage({
    required this.width,
    required this.height,
    required this.bgra,
  });

  final int width;
  final int height;
  final Uint8List bgra;
}

/// Why a PDF could not be opened.
enum PdfOpenFailure {
  /// It is encrypted and no password was given, or the one given is wrong.
  needsPassword,

  /// The file is not a PDF or is damaged.
  invalid,
}

class PdfOpenException implements Exception {
  const PdfOpenException(this.failure, [this.detail]);

  final PdfOpenFailure failure;
  final String? detail;

  @override
  String toString() => 'PdfOpenException($failure, $detail)';
}

/// An open PDF. Release it with [dispose].
abstract interface class PdfDocumentSession {
  int get pageCount;

  /// The size of page [index] in points (1/72 inch), at its natural scale.
  Future<({double width, double height})> pageSize(int index);

  /// Renders page [index] to [pixelWidth] pixels wide; the height follows the
  /// page's shape. Null when the page cannot be rendered.
  Future<RenderedPdfPage?> renderPage(int index, {required int pixelWidth});

  Future<void> dispose();
}

/// Opens PDF files. The PDF screen (B21) reads pages through this.
abstract interface class PdfRenderer {
  /// Opens the PDF at [filePath]. [password] is tried when the file needs
  /// one. Throws [PdfOpenException].
  Future<PdfDocumentSession> open(String filePath, {String? password});

  /// Opens a PDF held in memory (one that was just fetched). Throws
  /// [PdfOpenException]. The bytes are not copied; do not change them while
  /// the session is open.
  Future<PdfDocumentSession> openBytes(Uint8List bytes, {String? password});
}
