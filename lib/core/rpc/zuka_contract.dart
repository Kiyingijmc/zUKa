/// The RPC CONTRACT version this build targets — deliberately NOT the app's
/// marketing version (`pubspec.yaml` `version:`).
///
/// Three app releases can share one contract, and a contract can change with no
/// user-visible release, so the two are genuinely different numbers. Integer
/// comparison is also the only sane thing to do in PL/pgSQL; semver comparison
/// there is error-prone. Reading the real app version would need
/// `package_info_plus`, and ADR-034 constitutionally bounds pubspec.
///
/// Bump this ONLY together with a guarded-surface change, and raise
/// `client_contract_policy.min_contract` separately and deliberately — never in
/// the same breath. Bumping both at once locks out every installed build with
/// no transition window. See spec §3.1.
const int kZukaContractVersion = 1;

/// RPCs that FAIL CLOSED for an out-of-date client (spec §3.6, founder
/// decision). Money, entry, and organiser writes: proceeding against a contract
/// the client does not understand is dangerous.
///
/// This mirrors `kNoCacheRpcs` in zuka_rpc_client.dart — a named set enforced
/// structurally at the single wrapper, never by convention at call sites.
///
/// The SERVER is authoritative: `_assert_client_contract()` raises ZK426 inside
/// each of these functions. This set exists so the client can explain itself,
/// not so it can decide.
const Set<String> kContractGuardedRpcs = <String>{
  // money
  'initiate_ticket_purchase',
  'confirm_ticket_payment',
  'claim_free_ticket',
  // entry
  'check_in_ticket',
  'create_scanner_session',
  // organiser writes
  'create_gathering',
  'create_tier',
  'amend_tier',
  'go_live',
  'attach_gathering_poster',
};

/// RPCs that STAY OPEN for an out-of-date client.
///
/// Zero-login discovery is a sacred MVP proof — a version wall in front of
/// browsing is a regression of a constitutional invariant, not a safety
/// measure. And `my_tickets` stays open deliberately: blocking a person from
/// seeing their own ticket AT THE GATE because their app is one version behind
/// is worse than rendering it slightly stale. Read paths degrade; they do not
/// block.
const Set<String> kContractOpenRpcs = <String>{
  'discovery_feed',
  'discovery_feed_nearby',
  'gathering_detail',
  'my_tickets',
  'list_my_gatherings',
};
