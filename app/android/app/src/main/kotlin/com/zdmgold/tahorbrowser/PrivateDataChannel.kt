package com.zdmgold.tahorbrowser

import android.webkit.CookieManager
import android.webkit.WebStorage
import androidx.webkit.WebStorageCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Erases what one site stored, over `tahorbrowser/private_data`: `clear` takes
 * a host and answers true when everything was erased, false when this web view
 * is too old to erase a site's local storage.
 */
class PrivateDataChannel {
    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "tahorbrowser/private_data").setMethodCallHandler { call, result ->
            val host = call.arguments as? String
            when {
                call.method != "clear" -> result.notImplemented()
                host.isNullOrEmpty() -> result.success(true)
                WebViewFeature.isFeatureSupported(WebViewFeature.DELETE_BROWSING_DATA) ->
                    WebStorageCompat.deleteBrowsingDataForSite(WebStorage.getInstance(), host) {
                        result.success(true)
                    }
                else -> {
                    clearByHand(host)
                    result.success(false)
                }
            }
        }
    }

    /** Cookies and databases, which every web view can erase. */
    private fun clearByHand(host: String) {
        val cookies = CookieManager.getInstance()
        val domains = listOf("", "; Domain=$host", "; Domain=" + host.removePrefix("www."))
        for (scheme in listOf("https", "http")) {
            val url = "$scheme://$host/"
            val names = cookies.getCookie(url)?.split(";")?.map { it.substringBefore("=").trim() }
            for (name in names.orEmpty()) {
                for (domain in domains) {
                    cookies.setCookie(url, "$name=; Max-Age=0; Path=/$domain")
                }
            }
            WebStorage.getInstance().deleteOrigin("$scheme://$host")
        }
        cookies.flush()
    }
}
