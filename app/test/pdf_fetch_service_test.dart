import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/error/error_taxonomy.dart';
import 'package:tahorbrowser/core/services/pdf_fetch_service.dart';

import 'support/blocklist_support.dart';

void main() {
  final Uri url = Uri.parse('https://example.com/a.pdf');
  final Uint8List pdf = Uint8List.fromList(utf8.encode('%PDF-1.7\nbody'));

  late FakeHttpClient http;
  late PdfFetchService service;

  setUp(() {
    http = FakeHttpClient();
    service = PdfFetchService(http);
  });

  test('returns the bytes of a PDF and reports progress', () async {
    http.answer(url.toString(), pdf);
    http.progress.addAll(<(int, int?)>[(5, 13), (13, 13)]);
    final List<(int, int?)> seen = <(int, int?)>[];
    final Uint8List got = await service.fetch(
      url,
      onProgress: (int r, int? t) => seen.add((r, t)),
    );
    expect(got, pdf);
    expect(seen, <(int, int?)>[(5, 13), (13, 13)]);
  });

  test('an error status is a failure with the status', () async {
    http.answer(url.toString(), <int>[], status: 404);
    await expectLater(
      service.fetch(url),
      throwsA(
        isA<PdfFetchException>()
            .having((e) => e.failure, 'failure', PdfFetchFailure.http)
            .having((e) => e.status, 'status', 404),
      ),
    );
  });

  test('a page that is not a PDF is refused', () async {
    http.answer(url.toString(), utf8.encode('<html>sign in</html>'));
    await expectLater(
      service.fetch(url),
      throwsA(
        isA<PdfFetchException>().having(
          (e) => e.failure,
          'failure',
          PdfFetchFailure.notPdf,
        ),
      ),
    );
  });

  test('a body over the limit is refused', () async {
    http.answer(
      url.toString(),
      List<int>.filled(PdfFetchService.maxBytes + 1, 0),
    );
    await expectLater(
      service.fetch(url),
      throwsA(
        isA<PdfFetchException>().having(
          (e) => e.failure,
          'failure',
          PdfFetchFailure.tooLarge,
        ),
      ),
    );
  });

  test('a network failure is the network error, untouched', () async {
    http.failWith = const NetworkError.offline();
    await expectLater(service.fetch(url), throwsA(isA<NetworkError>()));
  });

  group('looksLikePdf', () {
    test('the header at the start, or within the first kilobyte', () {
      expect(PdfFetchService.looksLikePdf(pdf), isTrue);
      final Uint8List late = Uint8List.fromList(<int>[
        ...List<int>.filled(500, 0x20),
        ...utf8.encode('%PDF-1.4'),
      ]);
      expect(PdfFetchService.looksLikePdf(late), isTrue);
    });

    test('not past the first kilobyte, not without the dash, not empty', () {
      final Uint8List far = Uint8List.fromList(<int>[
        ...List<int>.filled(1100, 0x20),
        ...utf8.encode('%PDF-1.4'),
      ]);
      expect(PdfFetchService.looksLikePdf(far), isFalse);
      expect(
        PdfFetchService.looksLikePdf(Uint8List.fromList(utf8.encode('%PDF'))),
        isFalse,
      );
      expect(PdfFetchService.looksLikePdf(Uint8List(0)), isFalse);
    });
  });
}
