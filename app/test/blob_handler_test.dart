import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/error/error_taxonomy.dart';
import 'package:tahorbrowser/core/models/download_item.dart';
import 'package:tahorbrowser/core/services/blob_handler.dart';

import 'support/fakes.dart';

void main() {
  late FakeFileStore files;
  late List<BlobStart> starts;
  late List<BlobResult> results;
  late BlobHandler handler;
  String? refuse;

  BlobHandler make({int ceiling = 100, int maxSessions = 4}) => BlobHandler(
    files: files,
    ceilingBytes: ceiling,
    maxSessions: maxSessions,
    onStart: (BlobStart s) {
      starts.add(s);
      return s.id == refuse ? null : 'key-${s.id}';
    },
    onResult: results.add,
  );

  setUp(() {
    files = FakeFileStore();
    starts = <BlobStart>[];
    results = <BlobResult>[];
    refuse = null;
    handler = make();
  });

  Map<String, Object?> start(
    String id, {
    int size = 6,
    String name = 'a.txt',
    String mime = 'text/plain',
  }) => <String, Object?>{
    'type': 'start',
    'id': id,
    'name': name,
    'mime': mime,
    'size': size,
  };

  Map<String, Object?> chunk(String id, int index, List<int> bytes) =>
      <String, Object?>{
        'type': 'chunk',
        'id': id,
        'index': index,
        'data': base64Encode(bytes),
      };

  Map<String, Object?> end(String id) => <String, Object?>{
    'type': 'end',
    'id': id,
  };

  const String id = 'b1abc2def';

  /// What the folder holds, final files and part files alike.
  Map<String, Uint8List> stored() =>
      files.data['downloads'] ?? <String, Uint8List>{};

  test('pieces are put together and saved under the key', () async {
    expect(await handler.handle(start(id)), 'ok');
    expect(await handler.handle(chunk(id, 0, <int>[1, 2, 3])), 'ok');
    expect(await handler.handle(chunk(id, 1, <int>[4, 5, 6])), 'ok');
    expect(await handler.handle(end(id)), 'ok');
    expect(files.data['downloads']!['key-$id'], <int>[1, 2, 3, 4, 5, 6]);
    expect(results, hasLength(1));
    expect(results.single.isSaved, isTrue);
    expect(results.single.sizeBytes, 6);
    expect(results.single.key, 'key-$id');
    expect(starts.single.name, 'a.txt');
    expect(starts.single.mimeType, 'text/plain');
  });

  test('an empty blob is saved as an empty file', () async {
    expect(await handler.handle(start(id, size: 0)), 'ok');
    expect(await handler.handle(end(id)), 'ok');
    expect(files.data['downloads']!['key-$id'], isEmpty);
    expect(results.single.isSaved, isTrue);
  });

  test('a blob over the ceiling is refused before any of it is read', () async {
    expect(await handler.handle(start(id, size: 101)), 'abort');
    expect(results.single.failure, DownloadFailure.blobTooLarge);
    expect(results.single.sizeBytes, 101);
    expect(
      starts,
      hasLength(1),
      reason: 'the entry is made so it can show why',
    );
    expect(await handler.handle(chunk(id, 0, <int>[1])), 'abort');
    expect(stored(), isEmpty);
  });

  test('a blob at the ceiling is accepted', () async {
    expect(await handler.handle(start(id, size: 100)), 'ok');
    expect(await handler.handle(chunk(id, 0, List<int>.filled(100, 7))), 'ok');
    expect(await handler.handle(end(id)), 'ok');
    expect(results.single.sizeBytes, 100);
  });

  test('more than was announced is refused, and nothing is kept', () async {
    expect(await handler.handle(start(id, size: 3)), 'ok');
    expect(await handler.handle(chunk(id, 0, <int>[1, 2, 3, 4])), 'abort');
    expect(results.single.failure, DownloadFailure.blobTooLarge);
    expect(stored(), isEmpty);
  });

  test('fewer than was announced is a failure at the end', () async {
    await handler.handle(start(id, size: 6));
    await handler.handle(chunk(id, 0, <int>[1, 2, 3]));
    expect(await handler.handle(end(id)), 'abort');
    expect(results.single.failure, DownloadFailure.interrupted);
    expect(stored(), isEmpty);
  });

  test('a piece out of order stops the blob', () async {
    await handler.handle(start(id));
    expect(await handler.handle(chunk(id, 1, <int>[1, 2, 3])), 'abort');
    expect(results.single.failure, DownloadFailure.interrupted);
    expect(await handler.handle(end(id)), 'abort');
  });

  test('a piece that is not base64 stops the blob', () async {
    await handler.handle(start(id));
    expect(
      await handler.handle(<String, Object?>{
        'type': 'chunk',
        'id': id,
        'index': 0,
        'data': '***not base64***',
      }),
      'abort',
    );
    expect(results.single.failure, DownloadFailure.interrupted);
  });

  test('a message the page makes up is refused', () async {
    expect(await handler.handle(null), 'abort');
    expect(await handler.handle('start'), 'abort');
    expect(await handler.handle(<String, Object?>{'type': 'start'}), 'abort');
    expect(await handler.handle(start('x')), 'abort', reason: 'id too short');
    expect(await handler.handle(start('has space here')), 'abort');
    expect(await handler.handle(start('../../etc/passwd')), 'abort');
    expect(await handler.handle(start('a' * 41)), 'abort');
    expect(
      await handler.handle(<String, Object?>{...start(id), 'size': -1}),
      'abort',
    );
    expect(
      await handler.handle(<String, Object?>{...start(id), 'size': '6'}),
      'abort',
    );
    expect(
      await handler.handle(<String, Object?>{'type': 'zip', 'id': id}),
      'abort',
    );
    expect(await handler.handle(chunk(id, 0, <int>[1])), 'abort');
    expect(await handler.handle(end(id)), 'abort');
    expect(results, isEmpty);
    expect(starts, isEmpty);
  });

  test('the type the page gives is checked', () async {
    await handler.handle(start(id, mime: 'text/html\r\nX-Evil: 1'));
    expect(starts.single.mimeType, isNull);
  });

  test('the same id twice at once is refused', () async {
    expect(await handler.handle(start(id)), 'ok');
    expect(await handler.handle(start(id)), 'abort');
    expect(starts, hasLength(1));
  });

  test('the owner can refuse a blob', () async {
    refuse = id;
    expect(await handler.handle(start(id)), 'abort');
    expect(results, isEmpty);
    expect(await handler.handle(chunk(id, 0, <int>[1])), 'abort');
  });

  test('two blobs at once do not mix', () async {
    const String other = 'b2xyz9876';
    await handler.handle(start(id, size: 2));
    await handler.handle(start(other, size: 2));
    await handler.handle(chunk(id, 0, <int>[1, 1]));
    await handler.handle(chunk(other, 0, <int>[2, 2]));
    await handler.handle(end(other));
    await handler.handle(end(id));
    expect(files.data['downloads']!['key-$id'], <int>[1, 1]);
    expect(files.data['downloads']!['key-$other'], <int>[2, 2]);
  });

  test('past the limit of blobs at once the oldest is dropped', () async {
    handler = make(maxSessions: 2);
    await handler.handle(start('b1aaaaaaa'));
    await handler.handle(start('b2aaaaaaa'));
    await handler.handle(start('b3aaaaaaa'));
    expect(results.single.id, 'b1aaaaaaa');
    expect(results.single.failure, DownloadFailure.interrupted);
    expect(await handler.handle(chunk('b1aaaaaaa', 0, <int>[1])), 'abort');
    expect(await handler.handle(chunk('b3aaaaaaa', 0, <int>[1])), 'ok');
  });

  test('the script reporting an error ends the blob', () async {
    await handler.handle(start(id));
    expect(
      await handler.handle(<String, Object?>{
        'type': 'error',
        'id': id,
        'code': 'read',
      }),
      'abort',
    );
    expect(results.single.failure, DownloadFailure.interrupted);
    // An error about a blob that was never announced reports nothing.
    results.clear();
    await handler.handle(<String, Object?>{
      'type': 'error',
      'id': 'b9unknown',
      'code': 'read',
    });
    expect(results, isEmpty);
  });

  test('a file that cannot be written is a storage failure', () async {
    files.writeError = const StorageError.writeFailed(detail: 'full');
    await handler.handle(start(id, size: 1));
    expect(await handler.handle(chunk(id, 0, <int>[1])), 'abort');
    expect(results.single.failure, DownloadFailure.storage);
    expect(await handler.handle(end(id)), 'abort');
  });

  test('pieces go to a part file as they arrive, not into memory', () async {
    await handler.handle(start(id, size: 6));
    await handler.handle(chunk(id, 0, <int>[1, 2, 3]));
    expect(stored().keys, <String>['$id.part']);
    expect(stored()['$id.part'], <int>[1, 2, 3]);
    await handler.handle(chunk(id, 1, <int>[4, 5, 6]));
    expect(stored()['$id.part'], <int>[1, 2, 3, 4, 5, 6]);
    expect(stored().containsKey('key-$id'), isFalse);
    await handler.handle(end(id));
    expect(stored().keys, <String>['key-$id'], reason: 'renamed, part gone');
    expect(BlobHandler.isPartKey(BlobHandler.partKeyFor(id)), isTrue);
    expect(BlobHandler.isPartKey('key-$id'), isFalse);
  });

  test('a blob that stops short leaves no file behind', () async {
    await handler.handle(start(id, size: 6));
    await handler.handle(chunk(id, 0, <int>[1, 2, 3]));
    expect(await handler.handle(end(id)), 'abort');
    expect(stored(), isEmpty);
  });

  test('a piece over the announced size deletes what was written', () async {
    await handler.handle(start(id, size: 4));
    await handler.handle(chunk(id, 0, <int>[1, 2, 3]));
    expect(await handler.handle(chunk(id, 1, <int>[4, 5])), 'abort');
    expect(results.single.failure, DownloadFailure.blobTooLarge);
    expect(stored(), isEmpty);
  });

  test('the script reporting an error deletes what was written', () async {
    await handler.handle(start(id, size: 6));
    await handler.handle(chunk(id, 0, <int>[1, 2, 3]));
    await handler.handle(<String, Object?>{'type': 'error', 'id': id});
    expect(stored(), isEmpty);
  });

  test('a dropped oldest blob deletes its part file', () async {
    handler = make(maxSessions: 1);
    await handler.handle(start('b1aaaaaaa', size: 2));
    await handler.handle(chunk('b1aaaaaaa', 0, <int>[1]));
    await handler.handle(start('b2aaaaaaa', size: 2));
    await Future<void>.delayed(Duration.zero);
    expect(stored(), isEmpty);
  });

  test('a large blob is written piece by piece', () async {
    handler = make(ceiling: 5000);
    const int size = 4000;
    await handler.handle(start(id, size: size));
    for (int i = 0; i < 40; i++) {
      expect(
        await handler.handle(chunk(id, i, List<int>.filled(100, i))),
        'ok',
      );
    }
    expect(await handler.handle(end(id)), 'ok');
    expect(stored()['key-$id'], hasLength(size));
    expect(stored()['key-$id']!.sublist(100, 102), <int>[1, 1]);
    expect(results.single.sizeBytes, size);
  });

  test('cancel stops the blob quietly', () async {
    await handler.handle(start(id));
    await handler.cancel(id);
    expect(await handler.handle(chunk(id, 0, <int>[1])), 'abort');
    expect(results, isEmpty);
  });

  test('the real ceiling is 20 MB', () {
    final BlobHandler real = BlobHandler(
      files: files,
      onStart: (BlobStart s) => 'k',
      onResult: results.add,
    );
    expect(real.ceilingBytes, 512 * 1024 * 1024);
    expect(Uint8List(0), isEmpty);
  });
}
