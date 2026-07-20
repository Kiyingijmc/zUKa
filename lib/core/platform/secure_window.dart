import 'package:flutter/services.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Toggles Android `FLAG_SECURE` on the host window — blocks screenshots and
/// screen recording and keeps the surface out of the recents thumbnail.
///
/// §10.3 (Design Living Doc): the organiser **hand-off screen** and the operator
/// **PIN-entry screen** are security surfaces — a shared gate code + PIN is a key,
/// and a screenshot of it is that key leaking. Those screens call [enable] on
/// entry and [disable] on exit.
///
/// **Reference-counted (RF027 sec-review LOW):** `FLAG_SECURE` is a single
/// window-level flag, but more than one secure surface can be alive at once (a
/// Phase-2 camera scan screen pushed over the operator entry). A naive per-screen
/// clear-on-dispose would un-secure the whole window while a parent secret-bearing
/// screen is still beneath it. So [enable]/[disable] keep a depth counter and only
/// touch the native flag on the 0↔1 edge — the window stays secured until the
/// LAST secure screen leaves.
///
/// Implemented as an **in-repo `MethodChannel`, not a package** — the same
/// dependency-restraint precedent ADR-033 set (tile cache / location wrapper
/// in-repo rather than a plugin). No new pubspec entry, no ADR.
///
/// Every native call is best-effort: screenshot-blocking is a hardening layer, so
/// a platform without the handler (widget tests, desktop, a future iOS build) or a
/// failed flag set must **never** crash the security screen it protects. A genuine
/// failure on a real device (a `PlatformException`) leaves a Sentry breadcrumb so a
/// systemic FLAG_SECURE failure on some OEM device class is observable to the team.
class SecureWindow {
  SecureWindow._();

  static const MethodChannel _channel =
      MethodChannel('africa.zuka.zuka/secure_window');

  /// How many secure surfaces are currently mounted. The native flag is set on
  /// the 0→1 edge and cleared on the 1→0 edge only.
  static int _depth = 0;

  /// Enter a secure surface. Secures the window on the first one (0→1). Call in
  /// the screen's `initState`.
  static Future<void> enable() async {
    _depth++;
    if (_depth == 1) await _set(true);
  }

  /// Leave a secure surface. Clears the flag only when the last secure screen
  /// leaves (1→0). Call in the screen's `dispose`. Defensive against underflow.
  static Future<void> disable() async {
    if (_depth == 0) return;
    _depth--;
    if (_depth == 0) await _set(false);
  }

  static Future<void> _set(bool secure) async {
    try {
      await _channel.invokeMethod<void>('setSecure', {'secure': secure});
    } on MissingPluginException {
      // No native handler (tests / desktop / not-yet-iOS). Expected, not an
      // error — hardening is simply absent there. No breadcrumb (would be noise).
    } on PlatformException catch (e) {
      // A real device refused the flag. Keep the swallow (never crash a security
      // screen) but leave a trail — the value is not logged, only the fact that a
      // Crown-Jewel screen may be rendering unprotected on this device class.
      Sentry.addBreadcrumb(Breadcrumb(
        level: SentryLevel.warning,
        category: 'security',
        message: 'FLAG_SECURE setSecure($secure) failed',
        data: {'code': e.code},
      ));
    }
  }
}
