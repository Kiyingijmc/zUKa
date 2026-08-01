/// The ONLY file in ZUKA that imports `package:app_links` (ADR-034 addendum,
/// 2026-08-01). It converts the plugin's `Stream<Uri>` into calls on the pure
/// mapper in `deep_links.dart` and nothing else — no routing policy lives here,
/// so swapping the plugin is a one-file job and the policy stays unit-tested
/// without a platform channel.
///
/// Two entry paths, because Android has two:
/// * **cold start** — the app was not running; the intent that launched it is
///   read once by [resolveColdStartLocation] and becomes the router's initial
///   location, so the first frame is already the right screen (no flash of the
///   feed, then a jump).
/// * **warm start** — the app was already alive; the intent arrives on the
///   stream and [ZukaDeepLinkRouter] navigates.
///
/// Links that are not ours (notably `supabase_flutter`'s own auth-callback
/// links, which ride the same `AppLinks` singleton) map to `null` and are
/// ignored here — Supabase handles its own.
library;

import 'dart:async';

import 'package:app_links/app_links.dart';

import 'deep_links.dart';

/// Bound on the cold-start platform call. `getInitialLink` is local IPC — it
/// reads the launch Intent, it does not touch the network — so anything near a
/// second means the channel is wedged, not slow. Kept SHORT because this await
/// sits in front of the first frame: on a launch with no deep link at all, the
/// worst case is dead time against the zero-login-discovery proof.
/// **Owed at the device gate:** measure cold start with no link, on a 2GB
/// Android, and confirm this is not paid on every launch.
const Duration kColdStartLinkTimeout = Duration(milliseconds: 500);

/// Reads the intent that cold-started the app and maps it to a ZUKA location.
///
/// Returns `null` when there was no link, the link is not ours, or the platform
/// call fails or hangs. **Boot must never be held hostage by this**: it is
/// awaited (so the first frame is correct) but bounded by [timeout] and
/// swallows its errors — the worst case is that a deep link opens the feed
/// instead of the gathering, which is a degraded start, not a broken one.
///
/// [readInitialLink] is the seam the tests drive. It is a function rather than
/// an `AppLinks` instance because `AppLinks` is a singleton with a private
/// constructor and cannot be faked — an injection point nothing can inject into
/// is worse than none.
Future<String?> resolveColdStartLocation({
  Future<Uri?> Function()? readInitialLink,
  Duration timeout = kColdStartLinkTimeout,
}) async {
  try {
    final read = readInitialLink ?? AppLinks().getInitialLink;
    final uri = await read().timeout(timeout);
    if (uri == null) return null;
    return zukaDeepLinkLocation(uri);
  } catch (_) {
    // A missing plugin, a dead channel, or a timeout all mean the same thing to
    // the caller: start at the default route.
    return null;
  }
}

/// Locations an incoming link must NOT be allowed to interrupt.
///
/// `/scan` is the §10 gate scanner mid-shift. `MainActivity` is exported with a
/// BROWSABLE filter, so any installed app, tapped message, or NFC tag can push
/// a VIEW intent at us; `go()` replaces the location, which would pop the
/// scanner stack and dispose its `autoDispose` session — the operator would
/// have to re-enter the PIN, at the door, with a queue behind them. The gate is
/// modal to incoming links on purpose. No honest workflow is affected: the
/// in-app camera scanner does not route through intents.
const List<String> kDeepLinkSuppressedPrefixes = ['/scan'];

/// True when [currentLocation] is a surface a deep link must not interrupt.
bool isDeepLinkSuppressedAt(String currentLocation) =>
    kDeepLinkSuppressedPrefixes.any(currentLocation.startsWith);

/// Listens for links delivered while the app is already running and routes them.
///
/// [navigate] is the router's `go` and [currentLocation] reads the router's
/// present location — both injected rather than reached for, so the tests drive
/// this class with a plain [Stream] and two closures, no plugin and no emulator.
class ZukaDeepLinkRouter {
  ZukaDeepLinkRouter({
    required void Function(String location) navigate,
    required String Function() currentLocation,
    Stream<Uri>? links,
  })  : _navigate = navigate,
        _currentLocation = currentLocation,
        _links = links ?? AppLinks().uriLinkStream;

  final void Function(String location) _navigate;
  final String Function() _currentLocation;
  final Stream<Uri> _links;

  StreamSubscription<Uri>? _subscription;

  /// Begins listening. Safe to call once; a second call is ignored.
  void start() {
    _subscription ??= _links.listen(
      _onUri,
      // A platform-channel error must not take down the app over a link.
      onError: (Object _) {},
      cancelOnError: false,
    );
  }

  void _onUri(Uri uri) {
    final location = zukaDeepLinkLocation(uri);
    if (location == null) return; // not a ZUKA link — someone else's, or hostile

    final here = _currentLocation();
    // `app_links` replays the launch link to a new subscriber, so on a cold
    // deep start the first event is the screen we are ALREADY on. Comparing
    // against the live location — rather than remembering "was this the first
    // event" — handles that replay AND the person who re-scans the poster they
    // are already reading, and, crucially, cannot swallow a genuine scan if the
    // plugin turns out not to replay at all.
    if (location == here) return;
    if (isDeepLinkSuppressedAt(here)) return;

    _navigate(location);
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
  }
}
