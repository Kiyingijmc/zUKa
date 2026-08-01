/// Incoming deep links → a go_router location. The RECEIVING half of the T3
/// magnet (ADR-037 §5); `lib/features/templates/deep_link.dart` is the emitting
/// half. One file owns both directions of the contract's shape.
///
/// This file is deliberately **plugin-free** — no `package:app_links`, no
/// platform channel, nothing that needs an emulator. The plugin lives behind
/// one seam (`lib/app/deep_link_listener.dart`, ADR-034 addendum 2026-08-01);
/// every routing *decision* is here, as a pure function, so it is testable with
/// plain `flutter test`.
///
/// ## The threat model, in one line
/// An incoming URI is **attacker-supplied input**: anyone can print a QR, and
/// on Android an App Link opens the app with whatever a stranger encoded. So
/// this mapper is an allow-list, not a parser: it resolves exactly one shape —
/// the public, zero-login gathering reader — and returns `null` for everything
/// else. It cannot be talked into `/host`, `/scan`, or any authenticated
/// surface. Consistent with ADR-037 §5: the magnet **grants nothing**; it only
/// funnels a scanner to a page they could already reach with no login.
library;

/// The universal-link host — the same domain `deep_link.dart` emits.
const String kZukaLinkHost = 'zukaapp.com';

/// The app's custom scheme (`zuka://…`), matched case-insensitively by [Uri].
const String kZukaLinkScheme = 'zuka';

/// The one path prefix an external link may address: the gathering reader.
const String kZukaGatheringSegment = 'g';

/// Upper bound on an accepted gathering id. ZUKA GUIDs (`ZKA_GATH_<uuid>`) are
/// well under this; the cap exists so a pathological link cannot be used to
/// build an absurd location string.
const int kZukaMaxGatheringIdLength = 128;

final RegExp _gatheringIdPattern = RegExp(r'^[A-Za-z0-9_-]+$');

/// Maps an incoming [uri] to the go_router location it should open, or `null`
/// if the link is not one ZUKA accepts.
///
/// Accepted, and nothing else:
/// * `https://zukaapp.com/g/<id>` (and the `www.` form) — the QR magnet, which
///   ANY camera resolves;
/// * `zuka://g/<id>` — the app scheme used by in-app shares.
///
/// Both produce `/g/<id>`.
///
/// **Deliberately rejected**, each for a reason worth keeping:
/// * `…/g/<id>/vendors` and any other child path — those are authenticated
///   organiser/vendor *modes*. A stranger's printed QR must not be a door into
///   them, so the allow-list stops at the reader. Extra segments are a
///   rejection, never a silent truncation to `/g/<id>`: truncating would let a
///   crafted link masquerade as a magnet.
/// * an id carrying `/`, whitespace, `.`/`..`, or any character outside
///   `[A-Za-z0-9_-]` — path injection.
/// * every query parameter. ADR-037 §5's magnet may carry `?r=<resource>&n=<nonce>`;
///   those are non-functional provenance hints, so they are dropped here rather
///   than forwarded into the app's routing.
String? zukaDeepLinkLocation(Uri uri) {
  final segments = _zukaPathSegments(uri);
  if (segments == null) return null;
  if (segments.length != 2) return null;
  if (segments[0] != kZukaGatheringSegment) return null;

  final id = segments[1];
  if (id.isEmpty || id.length > kZukaMaxGatheringIdLength) return null;
  if (!_gatheringIdPattern.hasMatch(id)) return null;

  // Re-encode even though the charset above is already URL-safe: the location
  // is a string the router parses, and encoding it is the habit that survives
  // a future widening of the charset.
  return '/$kZukaGatheringSegment/${Uri.encodeComponent(id)}';
}

/// The ZUKA-relevant path segments of [uri], or `null` if the URI is not ours.
///
/// The two forms differ in where the first segment lives, and this is the exact
/// asymmetry that makes Flutter's built-in deep-link handling insufficient (see
/// the ADR-034 addendum): in `https://zukaapp.com/g/<id>` the `g` is a path
/// segment, but in `zuka://g/<id>` it is the **host** — a custom-scheme URI has
/// no authority in the usual sense, so `Uri` reads `g` as the host and `/<id>`
/// as the path. Normalising both to one segment list here is the whole job.
List<String>? _zukaPathSegments(Uri uri) {
  // `Uri` lower-cases scheme and host during parsing, so these compare safely.
  final host = uri.host;
  switch (uri.scheme) {
    case 'https':
      if (host != kZukaLinkHost && host != 'www.$kZukaLinkHost') return null;
      return _nonEmpty(uri.pathSegments);
    case kZukaLinkScheme:
      // Tolerate both `zuka://g/<id>` (host-form, what we emit) and
      // `zuka:///g/<id>` (empty authority) — hand-typed and OS-normalised
      // variants of the same link show up in the wild.
      return _nonEmpty([if (host.isNotEmpty) host, ...uri.pathSegments]);
    default:
      // Notably `http://` is NOT accepted: the magnet is https-only, and
      // honouring the cleartext form would legitimise a downgraded link.
      return null;
  }
}

/// Drops empty segments so a trailing slash (`/g/<id>/`) is not read as a
/// third, empty segment and rejected.
List<String> _nonEmpty(List<String> segments) =>
    segments.where((s) => s.isNotEmpty).toList(growable: false);
