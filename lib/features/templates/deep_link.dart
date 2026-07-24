/// The single source of truth for a Gathering's ZUKA deep links (T3, ADR-037).
///
/// The **magnet** on a rendered artifact (poster/ticket preview) grants NOTHING: it is
/// a link that funnels a scanner back into ZUKA (ADR-037 §5). The real access credential
/// is Smart-Bucket-only (ADR-036) and never a template QR.
///
/// Two forms, one truth:
/// * [zukaGatheringUrl] — the **https universal link**. This is what the QR encodes, so
///   ANY camera (no ZUKA installed) resolves it → the app (if the universal-link domain
///   association is live) or the web page → app store. The growth-loop contract.
/// * [zukaGatheringScheme] — the `zuka://g/<id>` app scheme, already routed to `/g/:id`
///   (`lib/app/router.dart`); used for in-app shares where the app is known present.
library;

/// The universal-link web base — the ONE place to change when the domain is confirmed.
/// The domain association (AASA / assetlinks.json on this host) is an ops/deploy
/// dependency; the QR is correct-by-construction and goes fully live once it is wired.
const String kZukaWebBase = 'https://zuka.ug';

String _requireId(String gatheringId) {
  final id = gatheringId.trim();
  if (id.isEmpty) {
    throw ArgumentError.value(gatheringId, 'gatheringId', 'must not be empty');
  }
  return id;
}

/// The https magnet — what a QR encodes. `https://zuka.ug/g/<id>`.
String zukaGatheringUrl(String gatheringId) => '$kZukaWebBase/g/${_requireId(gatheringId)}';

/// The `zuka://g/<id>` app-scheme link (already resolved by the `/g/:id` route).
String zukaGatheringScheme(String gatheringId) => 'zuka://g/${_requireId(gatheringId)}';
