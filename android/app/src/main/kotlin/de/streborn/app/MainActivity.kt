package de.streborn.app

import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.Settings
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The Android side of the app's platform channel
 * (lib/src/platform/device_platform.dart): while a speaker's page is on
 * screen, the volume keys control the speaker instead of the phone. It also
 * tells whether this is a TV, where a remote's arrows steer the app, and which
 * networks the phone is on.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var captureVolume = false
    private var lastStep = 0L
    private val networks by lazy {
        Networks(applicationContext) { channel?.invokeMethod("networks", it) }
    }
    private val saveFile by lazy { SaveFile(this) }
    private val crashReports by lazy { CrashReports(applicationContext) }

    override fun onCreate(savedInstanceState: Bundle?) {
        crashReports.start()
        super.onCreate(savedInstanceState)
        // For tool/android_crash_check.sh; a release build ignores it.
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            val main = Handler(Looper.getMainLooper())
            if (intent.getBooleanExtra("testHang", false)) {
                main.postDelayed({ Thread.sleep(60_000) }, 2_000)
            }
            // Sent by the main thread itself, the signal always finds it in
            // libc. From outside it can also hit Dart code, which a debug
            // build keeps in memory without a library to name.
            if (intent.getBooleanExtra("testSegv", false)) {
                main.postDelayed({ Process.sendSignal(Process.myPid(), 11) }, 2_000)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "de.streborn.app/platform"
        ).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "captureVolumeKeys" -> {
                        captureVolume = call.arguments == true
                        result.success(null)
                    }
                    "crashReport" -> result.success(crashReports.pending())
                    "clearCrashReport" -> {
                        crashReports.clear()
                        result.success(null)
                    }
                    "networks" -> result.success(networks.start())
                    "openWifiSettings" -> result.success(openWifiSettings())
                    "saveFile" -> saveFile.start(
                        call.argument("name"), call.argument("mime"), call.argument("bytes"), result
                    )
                    "isTv" -> result.success(isTv())
                    "fromStore" -> result.success(isFromPlay())
                    // 600 dp on the short side is Android's own line for a tablet.
                    "isTablet" -> result.success(resources.configuration.smallestScreenWidthDp >= 600)
                    else -> result.notImplemented()
                }
            }
        }
    }

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == SaveFile.REQUEST) saveFile.onResult(resultCode, data)
        else super.onActivityResult(requestCode, resultCode, data)
    }

    /** The app asks again when it is back in front (HomeNetwork.check). */
    override fun onStop() {
        networks.stop()
        super.onStop()
    }

    private fun openWifiSettings(): Boolean =
        listOf(Settings.ACTION_WIFI_SETTINGS, Settings.ACTION_SETTINGS).any {
            try {
                startActivity(Intent(it))
                true
            } catch (_: ActivityNotFoundException) {
                false
            } catch (_: SecurityException) {
                false
            }
        }

    /** The APK from GitHub has no page in Play that would take its review. */
    @Suppress("DEPRECATION")
    private fun isFromPlay(): Boolean =
        packageManager.getInstallerPackageName(packageName) == "com.android.vending"

    /** Some projectors run a TV system without saying "television". */
    private fun isTv(): Boolean {
        val mode = getSystemService(UiModeManager::class.java)?.currentModeType
        return mode == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            !packageManager.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN) &&
            !packageManager.hasSystemFeature("android.hardware.faketouch.multitouch.distinct") &&
            !packageManager.hasSystemFeature(PackageManager.FEATURE_PC)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        captureVolume = false
        networks.stop()
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val delta = when (event.keyCode) {
            KeyEvent.KEYCODE_VOLUME_UP -> 1
            KeyEvent.KEYCODE_VOLUME_DOWN -> -1
            else -> 0
        }
        if (delta == 0 || !captureVolume) return super.dispatchKeyEvent(event)
        // A held key repeats every 50 ms. Bounded to the page's own fastest
        // stepper rate, so holding it never blasts a room.
        if (event.action == KeyEvent.ACTION_DOWN &&
            (event.repeatCount == 0 || event.eventTime - lastStep >= HELD_STEP_MS)
        ) {
            lastStep = event.eventTime
            channel?.invokeMethod("volumeKey", delta)
        }
        return true
    }

    private companion object {
        const val HELD_STEP_MS = 140L
    }
}
