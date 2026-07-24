import 'package:flutter/services.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Drives the host window's brightness override to FULL while a scannable
/// surface is on screen, and hands control back to the system when it leaves.
///
/// Why it is not cosmetic: the Smart Bucket credential is read by a camera at a
/// venue door — often outdoors, often in Kampala daylight, often on a 2GB
/// Android whose auto-brightness has settled low to save battery. A dim screen
/// is an unscannable screen, and the fallback is a queue. §3.4 of the Smart
/// Bucket design therefore makes auto max-brightness part of the READY state,
/// not a nicety.
///
/// **Reference-counted, exactly like [SecureWindow]** (`secure_window.dart`) and
/// for the same reason: the override is a single window-level attribute, but
/// more than one bright surface can be alive at once (a future lock-screen
/// reveal pushed over the credential screen). A naive clear-on-dispose would
/// drop the whole window back to system brightness while a parent QR is still
/// beneath it, so [boost]/[restore] only touch the native attribute on the
/// 0↔1 edge.
///
/// Implemented as an **in-repo `MethodChannel`, not a package** — the same
/// dependency-restraint precedent ADR-033 set and `SecureWindow` follows. No new
/// pubspec entry, no ADR. It never *reads* the user's brightness and never
/// writes a system-wide setting: it sets a window-scoped override that Android
/// discards with the window, so nothing to leak and nothing to leave behind.
///
/// Every native call is best-effort. A platform without the handler (widget
/// tests, desktop, a future iOS build) or a refused attribute must **never**
/// crash the credential screen — a slightly dim QR still scans more often than
/// a crashed one. A genuine `PlatformException` on a real device leaves a Sentry
/// breadcrumb so a systemic failure on some OEM class is observable rather than
/// showing up only as unexplained slow gates.
class ScreenBrightness {
  ScreenBrightness._();

  static const MethodChannel _channel =
      MethodChannel('africa.zuka.zuka/screen_brightness');

  /// How many bright surfaces are currently mounted. The native override is set
  /// on the 0→1 edge and released on the 1→0 edge only.
  static int _depth = 0;

  /// Enter a surface that must be readable by a camera. Call in `initState`.
  static Future<void> boost() async {
    _depth++;
    if (_depth == 1) await _set(true);
  }

  /// Leave it. Releases the override only when the last bright surface goes
  /// (1→0). Call in `dispose`. Defensive against underflow.
  static Future<void> restore() async {
    if (_depth == 0) return;
    _depth--;
    if (_depth == 0) await _set(false);
  }

  static Future<void> _set(bool max) async {
    try {
      await _channel.invokeMethod<void>('setMaxBrightness', {'max': max});
    } on MissingPluginException {
      // No native handler (tests / desktop / not-yet-iOS). Expected, not an
      // error — the screen simply renders at system brightness.
    } on PlatformException catch (e) {
      Sentry.addBreadcrumb(Breadcrumb(
        level: SentryLevel.warning,
        category: 'device',
        message: 'setMaxBrightness($max) failed',
        data: {'code': e.code},
      ));
    }
  }
}
