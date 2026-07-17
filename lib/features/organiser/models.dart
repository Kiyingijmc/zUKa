import 'dart:math';

import 'package:flutter/foundation.dart';

/// Mint a random v4 UUID to use as an A1 idempotency `client_key` — one per
/// form-fill, stable across timeout retries of the same submission. `create_gathering`
/// and `create_tier` converge a replay carrying the same key onto the existing
/// row instead of double-creating (S048).
///
/// Deliberately dependency-free: the `uuid` package is only a transitive dep, and
/// promoting it to a direct dependency would be a stack change (ADR territory).
/// `Random.secure()` gives cryptographically strong bytes so two form-fills never
/// collide; the version/variant bits are set per RFC 4122 §4.4.
String mintClientKey() {
  final rnd = Random.secure();
  final b = List<int>.generate(16, (_) => rnd.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40; // version 4
  b[8] = (b[8] & 0x3f) | 0x80; // variant 10xx
  String h(int i) => b[i].toRadixString(16).padLeft(2, '0');
  return '${h(0)}${h(1)}${h(2)}${h(3)}-${h(4)}${h(5)}-${h(6)}${h(7)}-'
      '${h(8)}${h(9)}-${h(10)}${h(11)}${h(12)}${h(13)}${h(14)}${h(15)}';
}

/// A venue the organiser can pick (VenuePicker source — the anon/auth-readable
/// `venue` table, §5B). No venue-creation UI in scope this session.
@immutable
class VenueOption {
  const VenueOption({required this.id, required this.name});
  final String id;
  final String name;
}

/// The gathering medium — mirrors the DB check constraint
/// `gathering_medium IN ('physical','digital','hybrid')`.
enum GatheringMedium { physical, digital, hybrid }

extension GatheringMediumX on GatheringMedium {
  /// The exact token `create_gathering(p_gathering_medium)` expects.
  String get token => name; // physical | digital | hybrid
  String get label => switch (this) {
        GatheringMedium.physical => 'Physical',
        GatheringMedium.digital => 'Digital',
        GatheringMedium.hybrid => 'Hybrid',
      };

  /// Venue is required unless the gathering is purely Digital (§5B validation).
  bool get requiresVenue => this != GatheringMedium.digital;
}

/// A gathering-type chip. Label is human; [token] is the free-text value stored
/// in `gathering.gathering_type` (no DB CHECK — kept lowercase to match the
/// values already in the feed data: music/nightlife/comedy/arts/theatre/...).
@immutable
class GatheringTypeOption {
  const GatheringTypeOption(this.label, this.token);
  final String label;
  final String token;
}

const kGatheringTypes = <GatheringTypeOption>[
  GatheringTypeOption('Live music', 'music'),
  GatheringTypeOption('Nightlife', 'nightlife'),
  GatheringTypeOption('Comedy', 'comedy'),
  GatheringTypeOption('Theatre', 'theatre'),
  GatheringTypeOption('Arts', 'arts'),
  GatheringTypeOption('Networking', 'networking'),
  GatheringTypeOption('Sports screening', 'sports'),
  GatheringTypeOption('Other', 'other'),
];

/// Which fields failed client validation (§5B table). Empty == valid.
@immutable
class GatheringFormErrors {
  const GatheringFormErrors({
    this.title,
    this.venue,
    this.starts,
    this.ends,
    this.type,
  });

  final String? title;
  final String? venue;
  final String? starts;
  final String? ends;
  final String? type;

  bool get isEmpty =>
      title == null &&
      venue == null &&
      starts == null &&
      ends == null &&
      type == null;
}

/// The mutable draft the Create form (§5B) collects. Held in screen state so a
/// failed/offline submit or a backgrounded app never loses typed values (3G
/// reality — §8 form state).
class GatheringDraft {
  String title = '';
  GatheringMedium medium = GatheringMedium.physical;
  VenueOption? venue;
  DateTime? startsAt;
  DateTime? endsAt;
  GatheringTypeOption? type;

  /// Client-side validation, run BEFORE any RPC. The backend's `23514` duration
  /// guard is a backstop, not the first line of defence (§5B).
  GatheringFormErrors validate() {
    final t = title.trim();
    return GatheringFormErrors(
      title: t.isEmpty
          ? 'Give it a name.'
          : (t.length > 120 ? 'Keep the name under 120 characters.' : null),
      venue: (medium.requiresVenue && venue == null)
          ? 'Where is it? Pick a venue.'
          : null,
      starts: startsAt == null ? 'When does it start?' : null,
      ends: endsAt == null
          ? 'When does it end?'
          : (startsAt != null && !endsAt!.isAfter(startsAt!)
              ? 'End time must be after the start.'
              : null),
      type: type == null ? 'What kind of gathering?' : null,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TICKET TIERS (F006) — the organiser side of Vol 14 Ch2 (≤8 tiers per
// gathering: name · price · capacity). The attendee side (TierRow/PriceText)
// already exists in the living doc; this is what fills it.
// ─────────────────────────────────────────────────────────────────────────────

/// Vol 14 Ch2's eight-tier ceiling, mirrored client-side. The server raises
/// `check_violation` at 8 (`create_tier`); the client never lets you get there.
/// `gathering_detail` also returns only the 8 cheapest tiers — since the cap IS
/// 8, nothing an organiser creates here can be silently invisible.
const kMaxTiersPerGathering = 8;

/// **These seven names are magic, not labels.** `claim_free_ticket` (and the
/// paid path's `_issue_pending_ticket`) derive the ticket's class from the tier
/// name: `ticket_type := lower(tier_name)`, kept when it lands in this set,
/// otherwise coerced to `standard`. So a tier literally named "Comp" or "Staff"
/// mints comp/staff tickets. This is the S007/S008 `ticket_type`-FK gap, left
/// deliberately open — the client does not fight it, it just must not be
/// surprised by it. `General entry` → `standard`, which is why the default free
/// tier is safe.
const kMagicTierNames = <String>{
  'standard', 'group', 'table', 'vip', 'streaming', 'comp', 'staff',
};

/// The default tier a skipped tier-step creates (founder ruling (A)): free,
/// unlimited. Named so it does NOT collide with [kMagicTierNames] — it derives
/// `ticket_type = 'standard'`, the intended class.
const kDefaultTierName = 'General entry';

/// Same ceiling as the title field (§5B) — `gathering_tier.tier_name` is
/// `TEXT NOT NULL` with NO length cap and NO non-empty check in the schema, and
/// `create_tier` never validates it. There is no edit RPC, so a blank or absurd
/// name would be permanent on the attendee's Detail screen. The client is the
/// only line of defence here, not a backstop.
const kMaxTierNameLength = 120;

/// **THE integer parser for every number on the money path** — price AND
/// capacity. Returns null for anything that is not a clean non-negative integer.
///
/// Deliberately NOT `double`/`num` anywhere: `price_ugx` is BIGINT integer UGX
/// (SOUL.md), and a `double` that round-trips 5,000 today silently mangles a
/// bigger price later. Capacity is the same class of bug, so it shares this
/// parser rather than getting its own.
///
/// Rejects: empty · negatives · decimals · thousands separators · exponents ·
/// whitespace-inside · leading zeros · anything that overflows int64. The
/// `toString()` round-trip is what makes the last two impossible AND is what
/// makes a float regression detectable: a `double` cannot represent 2^53+1, so
/// swapping this for `double.parse(...).toInt()` changes the value and the
/// committed test goes red.
int? parseIntField(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (!RegExp(r'^\d+$').hasMatch(s)) return null; // no - . , space e +
  final v = int.tryParse(s); // int, never double, never num
  if (v == null) return null; // int64 overflow
  if (v.toString() != s) return null; // leading zeros / any lossy round-trip
  return v;
}

/// Where a tier row is in its lifecycle. `create_tier` is now idempotent (S048:
/// each row carries a [TierEntry.clientKey] the backend converges a replay onto),
/// so a dropped response + a re-tap can no longer duplicate the tier. Commit-once
/// stays as a first line of defence — [committed] is terminal, a row with a
/// `tier_id` is not resubmitted — but the client_key is the real guard, and it is
/// what makes the bounded network auto-retry safe.
enum TierStatus {
  /// Being typed. Not yet sent.
  editing,

  /// `create_tier` is in flight for this row. A second submit is a no-op.
  committing,

  /// `create_tier` returned a `tier_id`. **Never resubmitted.**
  committed,

  /// `create_tier` rejected it (or the network ate it — see
  /// [TierEntry.errorIsNetwork]). The typed values survive.
  failed,
}

/// One tier row in the organiser's editor. Immutable — the controller replaces
/// it wholesale, so the commit-once guard can never be defeated by a mutation.
@immutable
class TierEntry {
  const TierEntry({
    required this.key,
    required this.clientKey,
    this.name = '',
    this.priceText = '',
    this.capacityText = '',
    this.status = TierStatus.editing,
    this.tierId,
    this.error,
    this.errorIsNetwork = false,
    this.nameError,
    this.priceError,
    this.capacityError,
  });

  /// The default free tier a skipped step creates (ruling (A)). It is an
  /// ordinary [TierEntry] on purpose: Skip runs through the SAME commit-once
  /// submit path as a hand-typed tier, so a re-tapped Skip cannot produce two
  /// "General entry" rows — there is one guard, not two.
  const TierEntry.defaultFree({required this.key, required this.clientKey})
      : name = kDefaultTierName,
        priceText = '0',
        capacityText = '', // blank = NULL = unlimited
        status = TierStatus.editing,
        tierId = null,
        error = null,
        errorIsNetwork = false,
        nameError = null,
        priceError = null,
        capacityError = null;

  /// Stable local identity (NOT the server's `tier_id`, which only exists once
  /// committed). Rows are addressed by this so an await can't land on a shifted
  /// index.
  final int key;

  /// The A1 idempotency `client_key` for THIS tier row — minted once when the
  /// row is created and preserved by [copyWith] across every edit/retry, so a
  /// dropped-response re-submit of the same row converges on the existing tier
  /// instead of duplicating it. Passed as `create_tier(p_client_key)`.
  final String clientKey;

  final String name;
  final String priceText;
  final String capacityText;

  final TierStatus status;

  /// The server's `gathering_tier.id`. Non-null ⟺ [TierStatus.committed].
  final String? tierId;

  /// A mapped, user-safe row-level failure (RPC or network), or null.
  final String? error;

  /// True when [error] is a network failure that survived the bounded auto-retry
  /// ([OrganiserRepository] retries an idempotent `create_tier` on `isNetwork`).
  /// The row keeps its [clientKey], so a later hand re-tap converges on the same
  /// tier — safe, no duplicate. Calmer copy, retry stays enabled.
  final bool errorIsNetwork;

  final String? nameError;
  final String? priceError;
  final String? capacityError;

  bool get isCommitted => status == TierStatus.committed;
  bool get isBusy => status == TierStatus.committing;

  /// **Retry-only (RS048-F1).** The write MAY have landed — the response was lost,
  /// not refused. [clientKey] must stay stable so a re-tap converges; but the server
  /// converges on the KEY ALONE and ignores the replay's payload. So an editable
  /// row here would let an organiser change 3,000 → 5,000, re-tap, converge onto the
  /// OLD 3,000 tier, and then see 5,000 rendered on a locked CommittedTierCard — the
  /// buyer charged the DB's price, not the shown one. The row is frozen at exactly
  /// the values that were sent: [Try again] only — no edit, no Remove (Remove would
  /// be the same bug through a different door: drop the row, add a fresh one with a
  /// NEW key, and the maybe-landed tier duplicates).
  ///
  /// A HARD rejection is the opposite case: it definitively did not land, so nothing
  /// exists to diverge from and the row stays freely editable.
  bool get isRetryOnly => status == TierStatus.failed && errorIsNetwork;

  /// The parsed price, or null if the typed text isn't a clean integer.
  int? get priceUgx => parseIntField(priceText);

  /// The parsed capacity: blank is LEGAL and means NULL = unlimited. A non-blank
  /// value must still parse cleanly.
  int? get capacity =>
      capacityText.trim().isEmpty ? null : parseIntField(capacityText);

  bool get hasFieldErrors =>
      nameError != null || priceError != null || capacityError != null;

  /// Client validation, run BEFORE the RPC fires. `create_tier` checks the sign
  /// of price/capacity but NEVER the name, and the table permits `capacity = 0`
  /// — a tier sold out from birth (ZK410 on the first claim). With no edit RPC
  /// in existence, a bad row here is permanent. So this is the first line of
  /// defence, not a backstop.
  TierEntry validated() {
    final n = name.trim();
    final cap = capacityText.trim();
    return copyWith(
      nameError: n.isEmpty
          ? 'Name this ticket.'
          : (n.length > kMaxTierNameLength
              ? 'Keep the name under $kMaxTierNameLength characters.'
              : null),
      priceError: priceText.trim().isEmpty
          ? 'Set a price. Enter 0 for free.'
          : (parseIntField(priceText) == null
              ? 'Whole shillings only — no decimals, commas or minus.'
              : null),
      capacityError: cap.isEmpty
          ? null // blank = unlimited. Legal.
          : (parseIntField(cap) == null
              ? 'Whole number of tickets, or leave blank for unlimited.'
              : (parseIntField(cap) == 0
                  ? 'A capacity of 0 sells nothing. Leave blank for unlimited.'
                  : null)),
      clearRowError: true,
    );
  }

  TierEntry copyWith({
    String? name,
    String? priceText,
    String? capacityText,
    TierStatus? status,
    String? tierId,
    String? error,
    bool? errorIsNetwork,
    String? nameError,
    String? priceError,
    String? capacityError,
    bool clearRowError = false,
    bool clearFieldErrors = false,
  }) {
    return TierEntry(
      key: key,
      clientKey: clientKey,
      name: name ?? this.name,
      priceText: priceText ?? this.priceText,
      capacityText: capacityText ?? this.capacityText,
      status: status ?? this.status,
      tierId: tierId ?? this.tierId,
      error: clearRowError ? null : (error ?? this.error),
      errorIsNetwork: clearRowError ? false : (errorIsNetwork ?? this.errorIsNetwork),
      nameError: clearFieldErrors ? null : nameError,
      priceError: clearFieldErrors ? null : priceError,
      capacityError: clearFieldErrors ? null : capacityError,
    );
  }
}

/// The phase the Go-Live flow is in (drives which sub-screen §5B/§5C/confirm
/// renders). A single screen switches on this rather than three routes.
enum GoLivePhase {
  /// §5B — filling the create form.
  form,

  /// A write is in flight (create OR publish→go_live). Disable-on-submit.
  submitting,

  /// §5C — the DRAFT exists; offer Go Live now / Publish only.
  ready,

  /// The gathering is PUBLISHED but go_live failed — offer Go Live alone
  /// (must NOT publish again → 23514). Idempotent-by-state retry (§8).
  publishedNotLive,

  /// go_live returned — LiveConfirmation (coral), then loop-close to City Pulse.
  live,
}

/// The Go-Live flow's state. Immutable snapshot the controller emits.
@immutable
class GoLiveState {
  const GoLiveState({
    this.phase = GoLivePhase.form,
    this.gatheringId,
    this.title,
    this.bannerError,
    this.isOfflineError = false,
    this.retryOnly = false,
    this.tiers = const [],
    this.tierStepDone = false,
  });

  final GoLivePhase phase;

  /// Set once `create_gathering` returns (needed for publish/go_live).
  final String? gatheringId;

  /// The created gathering's title (for the Ready + confirmation summary).
  final String? title;

  /// A mapped, user-safe banner message (RPC/offline error), or null.
  final String? bannerError;

  /// True when [bannerError] is a network/offline failure (calmer copy, retry
  /// stays enabled) vs a hard RPC rejection.
  final bool isOfflineError;

  /// **Retry-only (RS048-F1) — the create form is frozen at the values that were
  /// sent.** Set when `create_gathering` failed ambiguously: the write may have
  /// landed, so the client_key must stay stable and a re-tap must replay the SAME
  /// payload. `create_gathering` converges on `(organiser_id, client_key)` alone and
  /// ignores the replay's values — so editing Starts to 21:00 and re-tapping would
  /// converge onto the 20:00 gathering while §5C Ready showed 21:00. With no edit
  /// RPC and no `list_my_gatherings` (A2 unbuilt), that divergence is permanent and
  /// invisible. The form locks instead; [Try again] is the only affordance.
  ///
  /// Cleared on a hard rejection (which definitively did not land → safe to edit)
  /// and on [GoLiveController.reset] (a genuinely new gathering, new key).
  final bool retryOnly;

  /// The organiser's tier rows (F006). Lives on the state, not in widget state,
  /// because the commit-once guard is an RPC-layer invariant that must be
  /// testable without pumping a widget. **A default (`const []`), NOT a
  /// `copyWith` survivor** — `createGathering` rebuilds `GoLiveState` wholesale
  /// (see the controller), so a fresh create always starts with no tiers.
  final List<TierEntry> tiers;

  /// True once the organiser has left the tier step for the §5C Ready summary
  /// (via "Done" or "Skip"). Also a constructor default so a fresh create
  /// re-opens the tier step.
  final bool tierStepDone;

  /// At least one tier row has a `tier_id`. This is the honest "is this
  /// gathering actually ticketable" signal the R1 Ready-pane truth-state keys
  /// off — never client-optimistic, only set when the server returned an id.
  bool get hasCommittedTier => tiers.any((t) => t.isCommitted);

  int get committedTierCount => tiers.where((t) => t.isCommitted).length;

  GoLiveState copyWith({
    GoLivePhase? phase,
    String? gatheringId,
    String? title,
    String? bannerError,
    bool clearBanner = false,
    bool? isOfflineError,
    bool? retryOnly,
    List<TierEntry>? tiers,
    bool? tierStepDone,
  }) {
    return GoLiveState(
      phase: phase ?? this.phase,
      gatheringId: gatheringId ?? this.gatheringId,
      title: title ?? this.title,
      bannerError: clearBanner ? null : (bannerError ?? this.bannerError),
      isOfflineError: isOfflineError ?? this.isOfflineError,
      retryOnly: retryOnly ?? this.retryOnly,
      tiers: tiers ?? this.tiers,
      tierStepDone: tierStepDone ?? this.tierStepDone,
    );
  }
}
