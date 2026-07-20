/// The operator gate-entry deep link (§10.2 hand-off). The organiser shares this
/// link (it carries the `scanner_session.id`); the operator opens it and types
/// only the PIN. The link alone is inert — `download_scanner_manifest` still
/// requires the PIN — so it is safe to copy/paste; the PIN travels separately
/// ("share them like keys").
///
/// Scheme mirrors the app's existing `zuka://` deep links (`zuka://host`,
/// `zuka://g/<id>`). The `/scan` route reads `s` from the query string.
String buildGateLink(String sessionId) => 'zuka://scan?s=$sessionId';

/// The query-parameter key carrying the session id on the `/scan` route.
const String kGateSessionParam = 's';

/// A short, human-recognisable reference for a session — the first 8 characters
/// of the UUID, upper-cased, grouped `XXXX-XXXX`. **Display only** (so the
/// organiser can eyeball which gate they set up); it is NOT the credential and
/// there is no backend lookup from it — the shared link carries the real id.
String gateReference(String sessionId) {
  final s = sessionId.replaceAll('-', '').toUpperCase();
  final head = s.length >= 8 ? s.substring(0, 8) : s.padRight(8, '0');
  return '${head.substring(0, 4)}-${head.substring(4, 8)}';
}
