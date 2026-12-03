package com.pichillilorenzo.flutter_inappwebview_android.content_blocker;

import android.os.Build;
import android.os.Handler;
import android.text.TextUtils;
import android.util.Log;
import android.webkit.WebResourceResponse;

import androidx.annotation.Nullable;

import com.pichillilorenzo.flutter_inappwebview_android.Util;
import com.pichillilorenzo.flutter_inappwebview_android.plugin_scripts_js.JavaScriptBridgeJS;
import com.pichillilorenzo.flutter_inappwebview_android.types.WebResourceRequestExt;
import com.pichillilorenzo.flutter_inappwebview_android.webview.in_app_webview.InAppWebView;

import java.io.ByteArrayInputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.MalformedURLException;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.URL;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.regex.Matcher;

import javax.net.ssl.SSLHandshakeException;

public class ContentBlockerHandler {
    protected static final String LOG_TAG = "ContentBlockerHandler";

    protected List<ContentBlocker> ruleList = new ArrayList<>();

    public ContentBlockerHandler() {}

    public ContentBlockerHandler(List<ContentBlocker> ruleList) {
        this.ruleList = ruleList;
    }

    public List<ContentBlocker> getRuleList() {
        return this.ruleList;
    }

    public void setRuleList(List<ContentBlocker> newRuleList) {
        this.ruleList = newRuleList;
    }

    @Nullable
    public WebResourceResponse checkUrl(final InAppWebView webView, WebResourceRequestExt request,
                                        ContentBlockerTriggerResourceType responseResourceType)
            throws URISyntaxException, InterruptedException, MalformedURLException {
        if (webView.customSettings.contentBlockers == null)
            return null;

        String url = request.getUrl();

        URI u;
        try {
            u = new URI(url);
        } catch (URISyntaxException e) {
            String[] urlSplit = url.split(":");
            String scheme = urlSplit[0];
            URL tempUrl = new URL(url.replace(scheme, "https"));
            u = new URI(scheme, tempUrl.getUserInfo(), tempUrl.getHost(), tempUrl.getPort(), tempUrl.getPath(), tempUrl.getQuery(), tempUrl.getRef());
        }
        String host = u.getHost();
        int port = u.getPort();
        String scheme = u.getScheme();
        // TAHOR PATCH 3: lower case once per request, not once per rule.
        String urlLower = url.toLowerCase(Locale.ROOT);
        // thread safe copy list
        List<ContentBlocker> ruleListCopy = new CopyOnWriteArrayList<ContentBlocker>(ruleList);

        for (ContentBlocker contentBlocker : ruleListCopy) {
            ContentBlockerTrigger trigger =  contentBlocker.getTrigger();
            List<ContentBlockerTriggerResourceType> resourceTypes = trigger.getResourceType();
            if (resourceTypes.contains(ContentBlockerTriggerResourceType.IMAGE) && !resourceTypes.contains(ContentBlockerTriggerResourceType.SVG_DOCUMENT)) {
                resourceTypes.add(ContentBlockerTriggerResourceType.SVG_DOCUMENT);
            }

            ContentBlockerAction action = contentBlocker.getAction();

            if (trigger.getUrlMatcher().matches(url, urlLower, host)) {

                // TAHOR PATCH 2: upstream returned here, so one rule whose type did not
                // fit ended the check for every rule after it. The next rule is tried.
                if (!resourceTypes.isEmpty() && !resourceTypes.contains(responseResourceType)) {
                    continue;
                }
                if (!trigger.getIfDomain().isEmpty()) {
                    boolean matchFound = false;
                    for (String domain : trigger.getIfDomain()) {
                        if ((domain.startsWith("*") && host.endsWith(domain.replace("*", ""))) || domain.equals(host)) {
                            matchFound = true;
                            break;
                        }
                    }
                    if (!matchFound)
                        return null;
                }
                if (!trigger.getUnlessDomain().isEmpty()) {
                    for (String domain : trigger.getUnlessDomain())
                        if ((domain.startsWith("*") && host.endsWith(domain.replace("*", ""))) || domain.equals(host))
                            return null;
                }

                final String[] webViewUrl = new String[1];
                if (!trigger.getLoadType().isEmpty() || !trigger.getIfTopUrl().isEmpty() || !trigger.getUnlessTopUrl().isEmpty()) {
                    final CountDownLatch latch = new CountDownLatch(1);
                    Handler handler = new Handler(webView.getWebViewLooper());
                    handler.post(new Runnable() {
                        @Override
                        public void run() {
                            webViewUrl[0] = webView.getUrl();
                            latch.countDown();
                        }
                    });
                    latch.await();
                }

                if (webViewUrl[0] != null) {
                    if (!trigger.getLoadType().isEmpty()) {
                        URI cUrl = new URI(webViewUrl[0]);
                        String cHost = cUrl.getHost();
                        int cPort = cUrl.getPort();
                        String cScheme = cUrl.getScheme();

                        if ( (trigger.getLoadType().contains("first-party") && cHost != null && !(cScheme.equals(scheme) && cHost.equals(host) && cPort == port)) ||
                                (trigger.getLoadType().contains("third-party") && cHost != null && cHost.equals(host)) )
                            continue; // TAHOR PATCH 2
                    }
                    if (!trigger.getIfTopUrl().isEmpty()) {
                        boolean matchFound = false;
                        for (String topUrl : trigger.getIfTopUrl()) {
                            if (webViewUrl[0].startsWith(topUrl)) {
                                matchFound = true;
                                break;
                            }
                        }
                        if (!matchFound)
                            return null;
                    }
                    if (!trigger.getUnlessTopUrl().isEmpty()) {
                        for (String topUrl : trigger.getUnlessTopUrl())
                            if (webViewUrl[0].startsWith(topUrl))
                                return null;
                    }
                }

                switch (action.getType()) {

                    case BLOCK:
                        return new WebResourceResponse("", "", null);

                    case CSS_DISPLAY_NONE:
                        final String cssSelector = action.getSelector();
                        final String jsScript = "(function(d) { " +
                                "   function hide () { " +
                                "       if (d.body != null && !d.getElementById('" + JavaScriptBridgeJS.get_JAVASCRIPT_BRIDGE_NAME() + "-css-display-none-style')) { " +
                                "           var c = d.createElement('style'); " +
                                "           c.id = '" + JavaScriptBridgeJS.get_JAVASCRIPT_BRIDGE_NAME() + "-css-display-none-style'; " +
                                "           c.innerHTML = '" + cssSelector + " { display: none !important; }'; " +
                                "           d.body.appendChild(c); " +
                                "       }" +
                                "       d.querySelectorAll('" + cssSelector + "').forEach(function (item, index) { " +
                                "           item.setAttribute('style', 'display: none !important;'); " +
                                "       }); " +
                                "   }; " +
                                "   hide(); " +
                                "   d.addEventListener('DOMContentLoaded', function(event) { hide(); }); " +
                                "})(document);";

                        final Handler handler = new Handler(webView.getWebViewLooper());
                        handler.postDelayed(new Runnable() {
                            @Override
                            public void run() {
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT) {
                                    webView.evaluateJavascript(jsScript, null);
                                } else {
                                    webView.loadUrl("javascript:" + jsScript);
                                }
                            }
                        }, 800);
                        break;

                    case MAKE_HTTPS:
                        if (scheme.equals("http") && (port == -1 || port == 80)) {
                            String urlHttps = url.replace("http://", "https://");

                            HttpURLConnection urlConnection = Util.makeHttpRequest(urlHttps, request.getMethod(), request.getHeaders());
                            if (urlConnection != null) {
                                try {
                                    byte[] dataBytes = Util.readAllBytes(urlConnection.getInputStream());
                                    if (dataBytes == null) {
                                        return null;
                                    }
                                    InputStream dataStream = new ByteArrayInputStream(dataBytes);

                                    String encoding = urlConnection.getContentEncoding();
                                    String contentType = urlConnection.getContentType();
                                    if (contentType == null) {
                                        contentType = "text/plain";
                                    } else {
                                        String[] contentTypeSplit = contentType.split(";");
                                        contentType = contentTypeSplit[0].trim();
                                        if (encoding == null) {
                                            encoding = (contentTypeSplit.length > 1 && contentTypeSplit[1].contains("charset="))
                                                    ? contentTypeSplit[1].replace("charset=", "").trim()
                                                    : "utf-8";
                                        }
                                    }

                                    String reasonPhrase = urlConnection.getResponseMessage();
                                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP && reasonPhrase != null) {
                                        Map<String, String> responseHeaders = new HashMap<>();
                                        for (Map.Entry<String, List<String>> responseHeader : urlConnection.getHeaderFields().entrySet()) {
                                            responseHeaders.put(responseHeader.getKey(), TextUtils.join(",", responseHeader.getValue()));
                                        }
                                        return new WebResourceResponse(contentType,
                                                encoding,
                                                urlConnection.getResponseCode(),
                                                reasonPhrase,
                                                responseHeaders,
                                                dataStream);
                                    } else {
                                        return new WebResourceResponse(contentType,
                                                encoding,
                                                dataStream);
                                    }
                                } catch (Exception e) {
                                    if (!(e instanceof SSLHandshakeException)) {
                                        Log.e(LOG_TAG, "", e);
                                    }
                                } finally {
                                    urlConnection.disconnect();
                                }
                            }

//                            Request mRequest = new Request.Builder().url(urlHttps).build();
//                            Response response = null;
//
//                            try {
//                                response = Util.getBasicOkHttpClient().newCall(mRequest).execute();
//                                byte[] dataBytes = response.body().bytes();
//                                InputStream dataStream = new ByteArrayInputStream(dataBytes);
//
//                                String[] contentTypeSplit = response.header("content-type", "text/plain").split(";");
//
//                                String contentType = contentTypeSplit[0].trim();
//                                String encoding = (contentTypeSplit.length > 1 && contentTypeSplit[1].contains("charset="))
//                                        ? contentTypeSplit[1].replace("charset=", "").trim()
//                                        : "utf-8";
//
//                                response.body().close();
//                                response.close();
//
//                                return new WebResourceResponse(contentType, encoding, dataStream);
//
//                            } catch (Exception e) {
//                                if (response != null) {
//                                    response.body().close();
//                                    response.close();
//                                }
//                                if (!(e instanceof SSLHandshakeException)) {
//                                    Log.e(LOG_TAG, "", e);
//                                }
//                            }
                        }
                        break;
                }
            }
        }
        return null;
    }
    
    @Nullable
    public WebResourceResponse checkUrl(final InAppWebView webView, WebResourceRequestExt request) throws URISyntaxException, InterruptedException, MalformedURLException {
        ContentBlockerTriggerResourceType responseResourceType = getResourceTypeFromUrl(request);
        return checkUrl(webView, request, responseResourceType);
    }

    @Nullable
    public WebResourceResponse checkUrl(final InAppWebView webView, WebResourceRequestExt request, String contentType) throws URISyntaxException, InterruptedException, MalformedURLException {
        ContentBlockerTriggerResourceType responseResourceType = getResourceTypeFromContentType(contentType);
        return checkUrl(webView, request, responseResourceType);
    }

    // TAHOR PATCH 1 (see third_party/flutter_inappwebview_android/PATCHES.md):
    // upstream made an HTTP HEAD request to every URL, before looking at any
    // rule, to learn its content type. That doubled every request, made the page
    // wait for it, and sent a request to every blocked host. The type is now
    // taken from the request itself and never from the network.
    public ContentBlockerTriggerResourceType getResourceTypeFromUrl(WebResourceRequestExt request) {
        if (request.isForMainFrame()) {
            return ContentBlockerTriggerResourceType.DOCUMENT;
        }
        String url = request.getUrl();
        int end = url.length();
        int query = url.indexOf('?');
        if (query >= 0) {
            end = query;
        }
        int fragment = url.indexOf('#');
        if (fragment >= 0 && fragment < end) {
            end = fragment;
        }
        String path = url.substring(0, end).toLowerCase(Locale.ROOT);
        int slash = path.lastIndexOf('/');
        int dot = path.lastIndexOf('.');
        String extension = (dot > slash && dot < path.length() - 1) ? path.substring(dot + 1) : "";
        switch (extension) {
            case "js":
            case "mjs":
                return ContentBlockerTriggerResourceType.SCRIPT;
            case "css":
                return ContentBlockerTriggerResourceType.STYLE_SHEET;
            case "svg":
                return ContentBlockerTriggerResourceType.SVG_DOCUMENT;
            case "png":
            case "jpg":
            case "jpeg":
            case "gif":
            case "webp":
            case "avif":
            case "ico":
            case "bmp":
                return ContentBlockerTriggerResourceType.IMAGE;
            case "woff":
            case "woff2":
            case "ttf":
            case "otf":
            case "eot":
                return ContentBlockerTriggerResourceType.FONT;
            case "mp3":
            case "mp4":
            case "m4a":
            case "m4v":
            case "webm":
            case "ogg":
            case "oga":
            case "ogv":
            case "wav":
            case "m3u8":
            case "mpd":
                return ContentBlockerTriggerResourceType.MEDIA;
            case "html":
            case "htm":
                return ContentBlockerTriggerResourceType.DOCUMENT;
            default:
                break;
        }
        Map<String, String> headers = request.getHeaders();
        if (headers != null) {
            String accept = headers.get("Accept");
            if (accept == null) {
                accept = headers.get("accept");
            }
            if (accept != null) {
                String a = accept.toLowerCase(Locale.ROOT);
                if (a.startsWith("image/")) {
                    return ContentBlockerTriggerResourceType.IMAGE;
                }
                if (a.startsWith("text/css")) {
                    return ContentBlockerTriggerResourceType.STYLE_SHEET;
                }
            }
        }
        return ContentBlockerTriggerResourceType.RAW;
    }

    public ContentBlockerTriggerResourceType getResourceTypeFromContentType(String contentType) {
        ContentBlockerTriggerResourceType responseResourceType = ContentBlockerTriggerResourceType.RAW;

        // https://developer.mozilla.org/en-US/docs/Web/HTTP/Basics_of_HTTP/MIME_types
        if (contentType.equals("text/css")) {
            responseResourceType = ContentBlockerTriggerResourceType.STYLE_SHEET;
        } else if (contentType.equals("image/svg+xml")) {
            responseResourceType = ContentBlockerTriggerResourceType.SVG_DOCUMENT;
        } else if (contentType.startsWith("image/")) {
            responseResourceType = ContentBlockerTriggerResourceType.IMAGE;
        } else if (contentType.startsWith("font/")) {
            responseResourceType = ContentBlockerTriggerResourceType.FONT;
        } else if (contentType.startsWith("audio/") || contentType.startsWith("video/") || contentType.equals("application/ogg")) {
            responseResourceType = ContentBlockerTriggerResourceType.MEDIA;
        } else if (contentType.endsWith("javascript")) {
            responseResourceType = ContentBlockerTriggerResourceType.SCRIPT;
        } else if (contentType.startsWith("text/")) {
            responseResourceType = ContentBlockerTriggerResourceType.DOCUMENT;
        }

        return responseResourceType;
    }
}
