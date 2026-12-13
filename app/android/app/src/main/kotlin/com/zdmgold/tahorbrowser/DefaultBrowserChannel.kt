package com.zdmgold.tahorbrowser

import android.app.Activity
import android.app.role.RoleManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Asks Android to make this app the default browser, over the
 * `tahorbrowser/default_browser` channel. `request` answers `asked` when a
 * system screen was opened, `already` when this app already is the default
 * browser and `failed` when nothing could be opened.
 */
class DefaultBrowserChannel(private val activity: Activity) :
    MethodChannel.MethodCallHandler {

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "request") {
            result.notImplemented()
            return
        }
        result.success(request())
    }

    private fun request(): String {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val roles = activity.getSystemService(RoleManager::class.java)
                if (roles != null && roles.isRoleAvailable(RoleManager.ROLE_BROWSER)) {
                    if (roles.isRoleHeld(RoleManager.ROLE_BROWSER)) return "already"
                    activity.startActivityForResult(
                        roles.createRequestRoleIntent(RoleManager.ROLE_BROWSER),
                        REQUEST_CODE,
                    )
                    return "asked"
                }
            }
            // Before Android 10, or where the role is not offered: the system's
            // list of default apps, where the browser is chosen.
            activity.startActivity(Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS))
            return "asked"
        } catch (e: ActivityNotFoundException) {
            return "failed"
        } catch (e: SecurityException) {
            return "failed"
        }
    }

    private companion object {
        const val CHANNEL = "tahorbrowser/default_browser"
        const val REQUEST_CODE = 4207
    }
}
