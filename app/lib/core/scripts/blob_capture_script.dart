import 'dart:convert';

import '../constants/app_constants.dart';

/// The name the page script calls to hand a blob to the app. The handler in
/// the web view registers under this name.
const String blobHandlerName = 'tahorBlob';

/// JavaScript that catches clicks on `blob:` and `data:` links and sends the
/// file to the app in pieces.
///
/// A blob lives only in the page that made it, so the app cannot download it
/// by address; the page has to read it. The script
///
/// * catches a click on a link to a blob or data address, and the same click
///   made by script (`a.click()`, or `dispatchEvent` on a link that is not in
///   the page, as FileSaver does), and cancels the navigation;
/// * ignores a click made by script when the person has not just touched the
///   page, so a page cannot fill the phone with files unasked;
/// * reads the blob, and sends `start` with its size, then the file in base64
///   pieces of [AppConstants.blobChunkBytes], then `end`. It waits for the
///   app's answer to each message and stops when it is not `ok`, which is how
///   the app refuses a file over [AppConstants.blobCeilingBytes] before any of
///   it is read;
/// * defines `window.__tahorBlobFetch(url, name)` for the app to ask for a
///   blob it was told about by address.
///
/// It runs at document start in the main frame and does nothing a second time.
final String blobCaptureScript = _template
    .replaceAll('__HANDLER__', jsonEncode(blobHandlerName))
    .replaceAll('__CEILING__', '${AppConstants.blobCeilingBytes}')
    .replaceAll('__CHUNK__', '${AppConstants.blobChunkBytes}');

/// The call that makes the page send the blob at [url], for a blob the app was
/// told about by address and not by a click.
String blobFetchCall(Uri url, {String? fileName}) =>
    'window.__tahorBlobFetch && window.__tahorBlobFetch('
    '${jsonEncode(url.toString())}, ${jsonEncode(fileName ?? '')});';

const String _template = r'''
(function () {
  'use strict';
  if (window.__tahorBlobCapture) { return; }
  window.__tahorBlobCapture = true;

  var HANDLER = __HANDLER__;
  var CEILING = __CEILING__;
  var CHUNK = __CHUNK__;

  function send(message) {
    try {
      return Promise.resolve(
        window.flutter_inappwebview.callHandler(HANDLER, message));
    } catch (e) {
      return Promise.resolve('abort');
    }
  }

  function newId() {
    return 'b' + Date.now().toString(36) +
        Math.random().toString(36).slice(2, 10);
  }

  function toBase64(blob) {
    return new Promise(function (resolve, reject) {
      var reader = new FileReader();
      reader.onload = function () {
        var text = String(reader.result);
        var comma = text.indexOf(',');
        resolve(comma < 0 ? '' : text.slice(comma + 1));
      };
      reader.onerror = function () { reject(reader.error); };
      reader.readAsDataURL(blob);
    });
  }

  function capturable(href) {
    if (typeof href !== 'string') { return false; }
    var scheme = href.slice(0, 5).toLowerCase();
    return scheme === 'blob:' || scheme === 'data:';
  }

  function touched() {
    var activation = navigator.userActivation;
    return !activation || activation.isActive;
  }

  async function capture(href, name) {
    var id = newId();
    try {
      // A data address is its own content: a huge one is refused without
      // being decoded.
      var guess = href.slice(0, 5).toLowerCase() === 'data:'
          ? Math.floor(href.length * 3 / 4) : -1;
      var blob = null;
      var size = guess;
      if (guess <= CEILING) {
        var response = await fetch(href);
        blob = await response.blob();
        size = blob.size;
      }
      var started = await send({
        type: 'start', id: id, name: name || '',
        mime: blob ? (blob.type || '') : '', size: size
      });
      if (started !== 'ok' || blob === null || size > CEILING) { return; }
      var index = 0;
      for (var offset = 0; offset < size; offset += CHUNK) {
        var data = await toBase64(blob.slice(offset, offset + CHUNK));
        var reply = await send({
          type: 'chunk', id: id, index: index, data: data
        });
        if (reply !== 'ok') { return; }
        index += 1;
      }
      await send({ type: 'end', id: id });
    } catch (e) {
      await send({ type: 'error', id: id, code: 'read' });
    }
  }

  function anchorOf(node) {
    while (node && node.nodeType === 1) {
      if (node.tagName === 'A' && node.hasAttribute('href')) { return node; }
      node = node.parentNode;
    }
    return null;
  }

  document.addEventListener('click', function (event) {
    var anchor = anchorOf(event.target);
    if (!anchor || !capturable(anchor.href)) { return; }
    if (!event.isTrusted && !touched()) { event.preventDefault(); return; }
    event.preventDefault();
    capture(anchor.href, anchor.getAttribute('download') || '');
  }, true);

  var originalClick = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function () {
    if (capturable(this.href)) {
      if (touched()) { capture(this.href, this.getAttribute('download') || ''); }
      return;
    }
    return originalClick.apply(this, arguments);
  };

  var originalDispatch = HTMLAnchorElement.prototype.dispatchEvent;
  HTMLAnchorElement.prototype.dispatchEvent = function (event) {
    if (event && event.type === 'click' && capturable(this.href)) {
      if (touched()) { capture(this.href, this.getAttribute('download') || ''); }
      return true;
    }
    return originalDispatch.apply(this, arguments);
  };

  window.__tahorBlobFetch = function (url, name) {
    return capturable(String(url))
        ? capture(String(url), String(name || '')) : Promise.resolve();
  };
})();
''';
