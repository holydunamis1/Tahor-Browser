import 'package:flutter_test/flutter_test.dart';
import 'package:tahorbrowser/core/constants/app_constants.dart';
import 'package:tahorbrowser/core/scripts/blob_capture_script.dart';

void main() {
  test('the script carries the handler name, ceiling and piece size', () {
    expect(blobCaptureScript, contains('var HANDLER = "tahorBlob";'));
    expect(
      blobCaptureScript,
      contains('var CEILING = ${AppConstants.blobCeilingBytes};'),
    );
    expect(
      blobCaptureScript,
      contains('var CHUNK = ${AppConstants.blobChunkBytes};'),
    );
    for (final String placeholder in <String>[
      '__HANDLER__',
      '__CEILING__',
      '__CHUNK__',
    ]) {
      expect(blobCaptureScript, isNot(contains(placeholder)));
    }
    expect(AppConstants.blobCeilingBytes, 20 * 1024 * 1024);
  });

  test('it runs once, and catches clicks made by the page too', () {
    expect(blobCaptureScript, contains('window.__tahorBlobCapture'));
    expect(blobCaptureScript, contains('HTMLAnchorElement.prototype.click'));
    expect(
      blobCaptureScript,
      contains('HTMLAnchorElement.prototype.dispatchEvent'),
    );
    expect(blobCaptureScript, contains('navigator.userActivation'));
  });

  test('the call to fetch a blob quotes the address safely', () {
    final String call = blobFetchCall(
      Uri.parse('blob:https://e.com/1234'),
      fileName: 'a "quoted" </script> name.txt',
    );
    expect(call, contains('"blob:https://e.com/1234"'));
    expect(call, contains(r'"a \"quoted\" </script> name.txt"'));
    expect(call.split('\n'), hasLength(1));
    expect(blobFetchCall(Uri.parse('data:text/plain,hi')), endsWith(', "");'));
  });
}
