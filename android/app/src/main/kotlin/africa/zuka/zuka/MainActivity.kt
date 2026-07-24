package africa.zuka.zuka

import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Hosts the app's two window-level toggles, both driven from lib/core/platform:
 *
 *  - `FLAG_SECURE` (`SecureWindow`). §10.3: the scanner hand-off and operator
 *    PIN-entry screens are security surfaces — a shared gate code + PIN is a key,
 *    so those screens block screenshots/recents while shown and clear the flag on
 *    exit. The Smart Bucket credential screen sets it too (design §3.4).
 *  - Brightness override (`ScreenBrightness`). The bucket QR is read by a camera
 *    at a venue door in daylight; a dim screen is an unscannable screen, so the
 *    credential screen drives the window to full while it is shown.
 *
 * Both are in-repo MethodChannels (ADR-033 in-repo precedent), no plugin.
 */
class MainActivity : FlutterActivity() {
    private val secureWindowChannel = "africa.zuka.zuka/secure_window"
    private val screenBrightnessChannel = "africa.zuka.zuka/screen_brightness"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, secureWindowChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecure" -> {
                        val secure = call.argument<Boolean>("secure") ?: true
                        runOnUiThread {
                            if (secure) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, screenBrightnessChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setMaxBrightness" -> {
                        val max = call.argument<Boolean>("max") ?: false
                        runOnUiThread {
                            // A WINDOW-scoped override, never a system setting: Android
                            // discards it with the window, so nothing is left behind on
                            // the device and no WRITE_SETTINGS permission is involved.
                            window.attributes = window.attributes.apply {
                                screenBrightness = if (max) {
                                    WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_FULL
                                } else {
                                    WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                                }
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
