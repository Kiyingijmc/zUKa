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
///
/// **The receiving half lives in `lib/app/deep_links.dart` (F040).** Both forms above
/// are now accepted by an OS-level intent-filter and mapped back to `/g/:id` — what
/// this file emits, that file must accept, and `test/deep_link_routing_test.dart`
/// pins the two together. Changing a shape here without changing it there breaks the
/// magnet silently, in the field, on a printed poster.
library;

/// The universal-link web base. CONFIRMED 2026-07-25: `zukaapp.com` is registered
/// (Cloudflare, held through 2027-07-25) — `zuka.ug` was unavailable.
///
/// Status of the domain association, updated 2026-08-01 (F040): the CLIENT half is
/// built — `android/app/src/main/AndroidManifest.xml` declares the `autoVerify`
/// App Link filter, and `supabase/functions/well-known-assetlinks` +
/// `supabase/functions/g-redirect` are in-repo and ready to deploy. THREE
/// founder-side steps remain before the https form resolves natively in the wild:
/// the real release-keystore SHA-256 fingerprint (an Edge secret), the
/// Cloudflare/DNS routing of `zukaapp.com` onto those functions, and iOS
/// (no `ios/` directory exists yet). Until then the https magnet still resolves —
/// through the browser to the store-redirect page — so the QR remains
/// correct-by-construction and the funnel is simply one hop longer.
const String kZukaWebBase = 'https://zukaapp.com';

String _requireId(String gatheringId) {
  final id = gatheringId.trim();
  if (id.isEmpty) {
    throw ArgumentError.value(gatheringId, 'gatheringId', 'must not be empty');
  }
  return id;
}

/// The https magnet — what a QR encodes. `https://zukaapp.com/g/<id>`.
String zukaGatheringUrl(String gatheringId) => '$kZukaWebBase/g/${_requireId(gatheringId)}';

/// The `zuka://g/<id>` app-scheme link (already resolved by the `/g/:id` route).
String zukaGatheringScheme(String gatheringId) => 'zuka://g/${_requireId(gatheringId)}';
