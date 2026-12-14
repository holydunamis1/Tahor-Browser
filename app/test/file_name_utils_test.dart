import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/storage/storage_keys.dart';
import 'package:tahorbrowser/core/utils/file_name_utils.dart';

void main() {
  group('sanitizeFileName', () {
    test('keeps one path segment, so a name cannot leave its folder', () {
      expect(sanitizeFileName('../../etc/passwd'), 'passwd');
      expect(sanitizeFileName(r'C:\Users\me\report.pdf'), 'report.pdf');
      expect(sanitizeFileName('a/b/c.txt'), 'c.txt');
      expect(sanitizeFileName('..'), fallbackFileName);
      expect(sanitizeFileName('dir/'), fallbackFileName);
    });

    test('removes control and direction-changing characters', () {
      expect(sanitizeFileName('a\u0000b\u0007c.txt'), 'abc.txt');
      // Right-to-left override: "invoice" then "fdp.exe" shown as "exe.pdf".
      expect(sanitizeFileName('invoice\u202Efdp.exe'), 'invoicefdp.exe');
      expect(sanitizeFileName('x\u200by.txt'), 'xy.txt');
    });

    test('replaces what some systems refuse', () {
      expect(sanitizeFileName('a<b>:c"d|e?f*g.pdf'), 'a_b__c_d_e_f_g.pdf');
    });

    test('drops leading and trailing dots and spaces', () {
      expect(sanitizeFileName('  ..hidden.txt'), 'hidden.txt');
      expect(sanitizeFileName('name.  '), 'name');
      expect(sanitizeFileName('a   b\t c.txt'), 'a b c.txt');
    });

    test('never returns nothing', () {
      expect(sanitizeFileName(''), fallbackFileName);
      expect(sanitizeFileName('   '), fallbackFileName);
      expect(sanitizeFileName('???'), fallbackFileName);
      expect(sanitizeFileName('', fallback: 'file'), 'file');
    });

    test('keeps names in any script', () {
      expect(sanitizeFileName('文档 (1).pdf'), '文档 (1).pdf');
      expect(sanitizeFileName('résumé.docx'), 'résumé.docx');
    });

    test('does not use a name the system reserves', () {
      expect(sanitizeFileName('CON'), '_CON');
      expect(sanitizeFileName('nul.txt'), '_nul.txt');
      expect(sanitizeFileName('COM1.log'), '_COM1.log');
      expect(sanitizeFileName('console.txt'), 'console.txt');
    });

    test('cuts a long name and keeps its extension', () {
      final String name = '${'a' * 300}.pdf';
      final String cut = sanitizeFileName(name);
      expect(cut.length, maxFileNameLength);
      expect(cut.endsWith('.pdf'), isTrue);
      expect(sanitizeFileName('b' * 300).length, maxFileNameLength);
    });

    test('does not cut a character in two', () {
      final String name = '${'😀' * 100}.txt';
      final String cut = sanitizeFileName(name);
      expect(cut.length, lessThanOrEqualTo(maxFileNameLength));
      expect(cut.endsWith('.txt'), isTrue);
      final String stem = cut.substring(0, cut.length - 4);
      expect(stem.runes.every((int r) => r == 0x1F600), isTrue);
    });
  });

  group('fileNameFor', () {
    test('prefers the name that was suggested', () {
      expect(
        fileNameFor(
          url: Uri.parse('https://e.com/x/y.zip'),
          suggested: 'Report 2026.pdf',
        ),
        'Report 2026.pdf',
      );
    });

    test('otherwise uses the last part of the address, decoded', () {
      expect(
        fileNameFor(url: Uri.parse('https://e.com/files/My%20File.zip?x=1')),
        'My File.zip',
      );
      expect(fileNameFor(url: Uri.parse('https://e.com/a/%ZZ.bin')), '%ZZ.bin');
    });

    test('falls back when the address says nothing', () {
      expect(fileNameFor(url: Uri.parse('https://e.com/')), 'download');
      expect(fileNameFor(url: Uri.parse('https://e.com')), 'download');
      expect(fileNameFor(url: Uri(scheme: 'blob')), 'download');
    });

    test('adds an extension from the type when the name has none', () {
      expect(
        fileNameFor(
          url: Uri.parse('https://e.com/get'),
          mimeType: 'application/pdf; charset=binary',
        ),
        'get.pdf',
      );
      expect(
        fileNameFor(url: Uri.parse('https://e.com/'), mimeType: 'image/png'),
        'download.png',
      );
      expect(
        fileNameFor(
          url: Uri.parse('https://e.com/a.pdf'),
          mimeType: 'application/zip',
        ),
        'a.pdf',
      );
      expect(
        fileNameFor(url: Uri.parse('https://e.com/a'), mimeType: 'nonsense'),
        'a',
      );
    });
  });

  group('uniqueFileName', () {
    test('keeps a name that is free', () {
      expect(uniqueFileName('a.pdf', <String>['b.pdf']), 'a.pdf');
    });

    test('numbers a name that is taken, without regard to case', () {
      expect(uniqueFileName('a.pdf', <String>['A.PDF']), 'a (1).pdf');
      expect(
        uniqueFileName('a.pdf', <String>['a.pdf', 'a (1).pdf']),
        'a (2).pdf',
      );
      expect(uniqueFileName('notes', <String>['notes']), 'notes (1)');
    });

    test('keeps the result within the length limit', () {
      final String long = '${'x' * 200}.txt';
      final String name = sanitizeFileName(long);
      final String next = uniqueFileName(name, <String>[name]);
      expect(next.length, lessThanOrEqualTo(maxFileNameLength));
      expect(next.endsWith(' (1).txt'), isTrue);
      expect(next, isNot(name));
    });
  });

  group('storageKeyFor', () {
    test('is a valid storage key for a name in any script', () {
      for (final String name in <String>[
        'report.pdf',
        '文档 (1).pdf',
        'a b.txt',
        '${'x' * 120}.zip',
      ]) {
        final String key = storageKeyFor('d1a2b3', name);
        expect(StorageKeys.isValidKey(key), isTrue, reason: name);
        expect(key.startsWith('d1a2b3-'), isTrue);
      }
    });

    test('keeps the extension when it must cut', () {
      final String key = storageKeyFor('d1a2b3', '${'x' * 200}.zip');
      expect(key.length, lessThanOrEqualTo(128));
      expect(key.endsWith('.zip'), isTrue);
    });

    test('differs for different downloads of the same name', () {
      expect(storageKeyFor('d1', 'a.pdf'), isNot(storageKeyFor('d2', 'a.pdf')));
    });
  });

  group('isStreamingManifest', () {
    test('knows HLS, DASH and Smooth Streaming', () {
      expect(
        isStreamingManifest(Uri.parse('https://e.com/v/index.m3u8'), null),
        isTrue,
      );
      expect(
        isStreamingManifest(Uri.parse('https://e.com/v/INDEX.M3U8?t=1'), null),
        isTrue,
      );
      expect(
        isStreamingManifest(Uri.parse('https://e.com/v/a.mpd'), null),
        isTrue,
      );
      expect(
        isStreamingManifest(Uri.parse('https://e.com/v/a.ism'), null),
        isTrue,
      );
      expect(
        isStreamingManifest(
          Uri.parse('https://e.com/play'),
          'application/vnd.apple.mpegurl',
        ),
        isTrue,
      );
      expect(
        isStreamingManifest(
          Uri.parse('https://e.com/play'),
          'application/x-mpegURL',
        ),
        isTrue,
      );
      expect(
        isStreamingManifest(
          Uri.parse('https://e.com/play'),
          'application/dash+xml',
        ),
        isTrue,
      );
    });

    test('is not fooled by ordinary files', () {
      expect(
        isStreamingManifest(Uri.parse('https://e.com/a.mp4'), 'video/mp4'),
        isFalse,
      );
      expect(
        isStreamingManifest(Uri.parse('https://e.com/m3u8.zip'), null),
        isFalse,
      );
    });
  });

  group('normalizeMimeType', () {
    test('drops parameters and case, and refuses what is not a type', () {
      expect(normalizeMimeType('Text/HTML; charset=utf-8'), 'text/html');
      expect(normalizeMimeType('application/pdf'), 'application/pdf');
      expect(normalizeMimeType(null), isNull);
      expect(normalizeMimeType(''), isNull);
      expect(normalizeMimeType('text'), isNull);
      expect(normalizeMimeType('a/b/c'), isNull);
      expect(normalizeMimeType('a b/c'), isNull);
      expect(normalizeMimeType('x/${'y' * 200}'), isNull);
      expect(normalizeMimeType('text/html\r\nX: y'), isNull);
    });
  });
}
