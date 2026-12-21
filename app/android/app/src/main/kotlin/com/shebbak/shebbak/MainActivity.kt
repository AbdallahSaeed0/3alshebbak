package com.shebbak.shebbak

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.enableEdgeToEdge
import android.provider.Settings
import android.os.PersistableBundle
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// A fragment activity: the fingerprint prompt (local_auth) needs one.
class MainActivity : FlutterFragmentActivity() {
    // Draw behind the status and navigation bars on every Android version, as
    // Android 15 already does; the app pads itself with the system insets.
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "shebbak/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "brand" -> result.success(Build.MANUFACTURER.lowercase())
                    // Unique to this app on this phone, and the same after the
                    // app is deleted and installed again (settings backup).
                    "installKey" -> result.success(
                        Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
                    )
                    "openAutostart" -> result.success(openAutostart())
                    "openBattery" -> result.success(openBattery())
                    "openAppDetails" -> result.success(openAppDetails())
                    "copySensitive" -> result.success(copySensitive(call.argument<String>("text") ?: ""))
                    "clearClip" -> result.success(clearClip(call.argument<String>("text") ?: ""))
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * A card number on the clipboard, marked sensitive: Android 13+ doesn't
     * show it in the copy preview, and keyboards that keep a clipboard
     * history (Gboard, Samsung) are asked not to keep it.
     */
    private fun copySensitive(text: String): Boolean {
        val clip = ClipData.newPlainText("card", text)
        clip.description.extras = PersistableBundle().apply {
            putBoolean(
                if (Build.VERSION.SDK_INT >= 33) ClipDescription.EXTRA_IS_SENSITIVE else "android.content.extra.IS_SENSITIVE",
                true,
            )
        }
        clipboard().setPrimaryClip(clip)
        return true
    }

    /** Takes [text] off the clipboard if it's still what's there. */
    private fun clearClip(text: String): Boolean {
        val cb = clipboard()
        val now = cb.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString()
        if (now != text) return false
        if (Build.VERSION.SDK_INT >= 28) cb.clearPrimaryClip() else cb.setPrimaryClip(ClipData.newPlainText("", ""))
        return true
    }

    private fun clipboard() = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager

    /** The phone maker's own "start in background" screen, where it has one. */
    private fun openAutostart(): Boolean {
        val screens = listOf(
            ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
            ComponentName("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"),
            ComponentName("com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity"),
            ComponentName("com.oplus.safecenter", "com.oplus.safecenter.startupapp.StartupAppListActivity"),
            ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
            ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
        )
        for (screen in screens) {
            if (launch(Intent().setComponent(screen))) return true
        }
        return openAppDetails()
    }

    /** Xiaomi's per-app battery saver screen; elsewhere the app's info page. */
    private fun openBattery(): Boolean {
        if (Build.MANUFACTURER.equals("xiaomi", true)) {
            val miui = Intent("miui.intent.action.HIDDEN_APPS_CONFIG_ACTIVITY")
                .setClassName("com.miui.powerkeeper", "com.miui.powerkeeper.ui.HiddenAppsConfigActivity")
                .putExtra("package_name", packageName)
                .putExtra("package_label", packageManager.getApplicationLabel(applicationInfo).toString())
            if (launch(miui)) return true
        }
        return openAppDetails()
    }

    private fun openAppDetails(): Boolean = launch(
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
    )

    private fun launch(intent: Intent): Boolean = try {
        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (e: Exception) {
        false
    }
}
