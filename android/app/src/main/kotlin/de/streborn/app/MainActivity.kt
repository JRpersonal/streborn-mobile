package de.streborn.app

import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The Android side of the app's platform channel
 * (lib/src/platform/device_platform.dart): while a speaker's page is on
 * screen, the volume keys control the speaker instead of the phone.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var captureVolume = false
    private var lastStep = 0L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "de.streborn.app/platform"
        ).also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "captureVolumeKeys") {
                    captureVolume = call.arguments == true
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        captureVolume = false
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
