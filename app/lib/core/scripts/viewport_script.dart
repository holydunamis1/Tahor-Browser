/// JavaScript, run as a page starts, that makes the page lay out at the
/// desktop width Chrome uses for "Desktop site" (980 px) whatever its own
/// `viewport` meta says. Android's web view has no switch for this; iPhone
/// does not need the script.
///
/// It is added only while the desktop version is chosen, and removed with a
/// reload when the person goes back to the mobile version, so there is no
/// matching script to put the original back.
const int desktopViewportWidth = 980;

const String desktopViewportScript =
    '''
(function () {
  var content = 'width=$desktopViewportWidth';
  function apply() {
    var head = document.head || document.documentElement;
    if (!head) { return; }
    // Every viewport tag is set, because a browser uses the last one it sees
    // and a page may add its own after this runs.
    var metas = document.querySelectorAll('meta[name="viewport"]');
    if (metas.length === 0) {
      var created = document.createElement('meta');
      created.setAttribute('name', 'viewport');
      head.appendChild(created);
      metas = [created];
    }
    for (var i = 0; i < metas.length; i++) {
      if (metas[i].getAttribute('content') !== content) {
        metas[i].setAttribute('content', content);
      }
    }
  }
  try { apply(); } catch (e) {}
  // The page may add or change its own viewport later, or start without a
  // head, so keep it in line until the document is done.
  var observer = new MutationObserver(function () {
    try { apply(); } catch (e) {}
  });
  observer.observe(document, {
    childList: true, subtree: true, attributes: true, attributeFilter: ['content']
  });
  document.addEventListener('DOMContentLoaded', function () {
    try { apply(); } catch (e) {}
  });
})();
''';
