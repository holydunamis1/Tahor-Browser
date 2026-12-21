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
/// * ignores a click made by script when the person has not touched the page
///   in the last 30 seconds, so a page cannot fill the phone with files unasked;
/// * reads the blob, and sends `start` with its size, then the file in base64
///   pieces of [AppConstants.blobChunkBytes], then `end`. It waits for the
///   app's answer to each message and stops when it is not `ok`, which is how
///   the app refuses a file over [AppConstants.blobCeilingBytes] before any of
///   it is read;
/// * defines `window.__tahorBlobFetch(url, name)` for the app to ask for a
///   blob it was told about by address;
/// * remembers, in the page's memory only, the last few forms the page sent by
///   POST, and tells the app only the address each went to. A form that
///   answers with a file cannot be downloaded again by address (the web view
///   gives the app no method or form data), so when the person agrees the
///   script sends the form again, `window.__tahorResendForm(url, name)`, and
///   sends the answer to the app as a blob. A remembered form is used once and
///   forgotten after two minutes.
///
/// It runs at document start in the main frame and does nothing a second time.
final String blobCaptureScript = _template
    .replaceAll('__HANDLER__', jsonEncode(blobHandlerName))
    .replaceAll('__CEILING__', '${AppConstants.blobCeilingBytes}')
    .replaceAll('__CHUNK__', '${AppConstants.blobChunkBytes}');

/// The call that makes the page send the form that produced the file at [url]
/// again, once, and send the answer to the app.
String formResendCall(Uri url, {String? fileName}) =>
    'window.__tahorResendForm && window.__tahorResendForm('
    '${jsonEncode(url.toString())}, ${jsonEncode(fileName ?? '')});';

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
  var RESEND_WINDOW_MS = 120000;
  var TOUCH_WINDOW_MS = 30000;

  // The last forms this page sent by POST, kept in this page's memory only:
  // the fields never go to the app, only the address they were sent to.
  var posts = [];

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

  // When the person last touched the page. The browser's own "active" state
  // lasts five seconds, which is shorter than an export that fetches its data
  // first, so the script keeps its own, longer, count.
  var lastTouch = 0;
  ['pointerdown', 'touchend', 'keydown', 'click'].forEach(function (type) {
    document.addEventListener(type, function (event) {
      if (event.isTrusted) { lastTouch = Date.now(); }
    }, true);
  });

  function touched() {
    var activation = navigator.userActivation;
    return (activation && activation.isActive) ||
        Date.now() - lastTouch < TOUCH_WINDOW_MS;
  }

  // Sends a blob to the app: its size first, so the app can refuse it before
  // any of it is read, then the pieces, then the end. With no blob, only the
  // announcement is sent (a size the page guessed, to be refused).
  async function sendBlob(blob, name, size) {
    var id = newId();
    try {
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

  async function capture(href, name) {
    try {
      // A data address is its own content: a huge one is refused without
      // being decoded.
      var guess = href.slice(0, 5).toLowerCase() === 'data:'
          ? Math.floor(href.length * 3 / 4) : -1;
      if (guess > CEILING) { await sendBlob(null, name, guess); return; }
      var response = await fetch(href);
      var blob = await response.blob();
      await sendBlob(blob, name, blob.size);
    } catch (e) {
      await send({ type: 'error', id: newId(), code: 'read' });
    }
  }

  function filenameFrom(header) {
    if (!header) { return ''; }
    var star = /filename\*\s*=\s*UTF-8''([^;]+)/i.exec(header);
    if (star) {
      try { return decodeURIComponent(star[1].trim()); } catch (e) { /* next */ }
    }
    var plain = /filename\s*=\s*"([^"]*)"/i.exec(header) ||
        /filename\s*=\s*([^;]+)/i.exec(header);
    return plain ? plain[1].trim() : '';
  }

  // Sends the form that produced the file at [url] again, and sends the answer
  // to the app as a blob. The app asks only after the person said yes.
  async function resend(url, name) {
    var target = String(url).split('#')[0];
    var now = Date.now();
    var found = -1;
    for (var i = posts.length - 1; i >= 0; i--) {
      if (now - posts[i].at > RESEND_WINDOW_MS) { break; }
      if (posts[i].action.split('#')[0] === target) { found = i; break; }
    }
    if (found < 0) { await send({ type: 'noresend', action: target }); return; }
    var post = posts.splice(found, 1)[0];
    try {
      var body = post.enctype === 'multipart/form-data'
          ? post.data : new URLSearchParams(post.data);
      var response = await fetch(target, {
        method: 'POST', body: body, credentials: 'include'
      });
      if (!response.ok) { await send({ type: 'noresend', action: target }); return; }
      var blob = await response.blob();
      await sendBlob(
        blob,
        filenameFrom(response.headers.get('Content-Disposition')) || name || '',
        blob.size);
    } catch (e) {
      await send({ type: 'noresend', action: target });
    }
  }

  document.addEventListener('submit', function (event) {
    try {
      var form = event.target;
      if (!form || form.tagName !== 'FORM') { return; }
      var submitter = event.submitter || null;
      function attribute(name, formName) {
        return (submitter && submitter.getAttribute(formName)) ||
            form.getAttribute(name) || '';
      }
      if (attribute('method', 'formmethod').toLowerCase() !== 'post') { return; }
      var action = new URL(
        attribute('action', 'formaction'), document.baseURI).href;
      var enctype = (attribute('enctype', 'formenctype') ||
          'application/x-www-form-urlencoded').toLowerCase();
      var data = submitter ? new FormData(form, submitter) : new FormData(form);
      posts.push({ action: action, enctype: enctype, data: data, at: Date.now() });
      while (posts.length > 3) { posts.shift(); }
      send({ type: 'form', action: action });
    } catch (e) { /* a form that cannot be read is sent as usual */ }
  }, true);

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
  window.__tahorResendForm = function (url, name) {
    return resend(url, String(name || ''));
  };
})();
''';
