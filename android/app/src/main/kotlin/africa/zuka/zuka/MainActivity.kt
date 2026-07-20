package africa.zuka.zuka

import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Hosts the sole `FLAG_SECURE` toggle for the app (`SecureWindow`, lib/core/platform).
 * §10.3: the scanner hand-off and operator PIN-entry screens are security surfaces —
 * a shared gate code + PIN is a key, so those screens block screenshots/recents while
 * shown and clear the flag on exit. An in-repo MethodChannel (ADR-033 in-repo
 * precedent), no plugin.
 */
class MainActivity : FlutterActivity() {
    private val secureWindowChannel = "africa.zuka.zuka/secure_window"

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
    }
}
