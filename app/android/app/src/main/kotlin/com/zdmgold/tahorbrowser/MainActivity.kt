package com.zdmgold.tahorbrowser

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Hands the web links other apps open in this one to Dart, over the
 * `tahorbrowser/links` channel: `initialLink` answers with the link the app
 * was started with, and `link` is called for each one that arrives later.
 */
class MainActivity : FlutterActivity() {
    private var linkChannel: MethodChannel? = null

    /** The link the app was started with, until Dart has asked for it. */
    private var launchLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A recreated activity, or one brought back from the recent apps list,
        // is given the intent it was first started with. That link was opened
        // already; opening it again would add a tab nobody asked for.
        val fromHistory =
            intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        launchLink = if (savedInstanceState == null && !fromHistory) linkOf(intent) else null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val channel = MethodChannel(messenger, LINKS_CHANNEL)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "initialLink" -> {
                    result.success(launchLink)
                    launchLink = null
                }
                else -> result.notImplemented()
            }
        }
        linkChannel = channel
        DefaultBrowserChannel(this).register(messenger)
        PrivateDataChannel().register(messenger)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        linkOf(intent)?.let { linkChannel?.invokeMethod("link", it) }
    }

    /** The web address of a view intent, or null for anything else. */
    private fun linkOf(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val uri = intent.data ?: return null
        val scheme = uri.scheme?.lowercase() ?: return null
        return if (scheme == "http" || scheme == "https") uri.toString() else null
    }

    private companion object {
        const val LINKS_CHANNEL = "tahorbrowser/links"
    }
}
