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
/// `venue` table, §5B). Also the shape a freshly pin-dropped venue folds into
/// (F021 `create_venue` — `id` = the returned `venue_id`, `name` = as typed).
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
/// in `gathering.gathering_types` (no DB vocabulary CHECK — kept lowercase to
/// match the values already in the feed data: music/nightlife/comedy/...).
///
/// UI-label note (S060 naming ruling): the schema/RPC/event layer says
/// `gathering_type(s)` and never `experience_type`, so "Experience Capital"
/// (Vol 03) is never shadowed. "Experiences" is allowed as a UI label only —
/// the same latitude ADR-011 gives the UI to say "Events" over `gathering`.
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

/// The cardinality band `create_gathering` enforces server-side (S060:
/// `p_gathering_types must contain between 1 and 6 values`, plus the table's
/// `gathering_types_cardinality_chk`). Mirrored here so the form never lets an
/// organiser build a payload the backend will reject — the server guard stays
/// the backstop, not the first line of defence (§5B).
const kMinGatheringTypes = 1;
const kMaxGatheringTypes = 6;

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

  /// 1–6 experience types (S060). Order is selection order — the backend stores
  /// the array as sent, so the first chip tapped reads first everywhere.
  /// Mutated in place by the chip group's toggle; [validate] bounds it.
  final List<GatheringTypeOption> types = <GatheringTypeOption>[];

  /// The tokens `create_gathering(p_gathering_types)` expects, in selection order.
  List<String> get typeTokens => [for (final t in types) t.token];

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
      // Distinct copy per bound: an empty selection and an over-full one are
      // different mistakes and must not share a message.
      type: types.length < kMinGatheringTypes
          ? 'What kind of gathering?'
          : (types.length > kMaxGatheringTypes
              ? 'Pick up to $kMaxGatheringTypes types.'
              : null),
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

// ─────────────────────────────────────────────────────────────────────────────
// TIER AMENDMENT AFTER GO-LIVE (F017) — the organiser side of `amend_tier` (S059).
// `create_tier` above is create-only; this is the one guarded EDIT path. Unlike
// the create flow (in-memory `TierEntry` rows the organiser is typing), amendment
// operates on tiers ALREADY committed on a live gathering, loaded fresh from the
// DB (RLS-scoped `gathering_tier` read — the organiser sees only their OWN tiers).
// ─────────────────────────────────────────────────────────────────────────────

/// One committed ticket tier loaded for amendment (F017). Carries the
/// AUTHORITATIVE server values — the amend flow diffs the edited form against
/// these to build a partial update, and re-seeds them from `amend_tier`'s returned
/// row after a successful edit (no re-read). `price_ugx` is BIGINT integer UGX
/// (SOUL.md) and is NOT NULL in the schema; `capacity` null = unlimited.
@immutable
class AmendableTier {
  const AmendableTier({
    required this.id,
    required this.name,
    required this.priceUgx,
    required this.capacity,
    required this.ticketsSold,
  });

  final String id;
  final String name;
  final int priceUgx;
  final int? capacity;
  final int ticketsSold;

  bool get isFree => priceUgx == 0;
  bool get hasFiniteCapacity => capacity != null;

  /// Decode a row from the RLS-scoped `gathering_tier` table read
  /// ([OrganiserRepository.listMyTiers]) — the primary key column is `id`.
  factory AmendableTier.fromRow(Map<String, dynamic> r) => AmendableTier(
        id: r['id'] as String,
        name: (r['tier_name'] as String?) ?? '',
        priceUgx: (r['price_ugx'] as num?)?.toInt() ?? 0,
        capacity: (r['capacity'] as num?)?.toInt(),
        ticketsSold: (r['tickets_sold'] as num?)?.toInt() ?? 0,
      );

  /// Decode `amend_tier`'s authoritative post-amend return row — its id column is
  /// named `tier_id` (the RETURNS TABLE shape, RPC contract §6), not `id`.
  factory AmendableTier.fromAmendResult(Map<String, dynamic> r) => AmendableTier(
        id: r['tier_id'] as String,
        name: (r['tier_name'] as String?) ?? '',
        priceUgx: (r['price_ugx'] as num?)?.toInt() ?? 0,
        capacity: (r['capacity'] as num?)?.toInt(),
        ticketsSold: (r['tickets_sold'] as num?)?.toInt() ?? 0,
      );
}

/// The partial-update payload for `amend_tier`, computed by diffing the edited
/// draft against the loaded [AmendableTier]. Only CHANGED fields are non-null —
/// a `NULL` param tells the RPC "leave unchanged". [isEmpty] ⇒ nothing changed ⇒
/// the client MUST NOT fire `amend_tier` (an all-NULL call is a `23514`, and even
/// a same-value re-fire is redundant event-log noise — RPC contract §6).
@immutable
class TierAmendDiff {
  const TierAmendDiff({this.name, this.priceUgx, this.capacity});
  final String? name;
  final int? priceUgx;
  final int? capacity;

  bool get isEmpty => name == null && priceUgx == null && capacity == null;
}

/// The result of validating an edited amend draft: per-field errors plus, when
/// clean, the [TierAmendDiff] to send. Pure/immutable so the guard logic is
/// unit-testable without pumping a widget (the same discipline as [TierEntry]).
@immutable
class AmendDraftResult {
  const AmendDraftResult({
    this.nameError,
    this.priceError,
    this.capacityError,
    this.diff = const TierAmendDiff(),
  });

  final String? nameError;
  final String? priceError;
  final String? capacityError;

  /// Valid ONLY when [hasErrors] is false.
  final TierAmendDiff diff;

  bool get hasErrors =>
      nameError != null || priceError != null || capacityError != null;
}

/// Validate an amend draft against the loaded tier and, when clean, compute the
/// partial-update diff. THE client-side first line of defence for the three S059
/// guards, so the organiser sees honest copy instead of a raw `23514`:
///
///  - **Capacity floor** (reject-only, ADR-014): a finite capacity below
///    `tickets_sold` is refused here; the RPC's `23514` is only a race backstop.
///  - **Make-unlimited-once-finite is impossible** (S059 NULL-sentinel gap): once
///    a tier has a finite capacity, clearing the field is an error — `NULL` means
///    "unchanged", never "clear to unlimited". Going unlimited→finite IS allowed.
///  - **Free↔paid boundary**: a price change crossing `price_ugx = 0` in either
///    direction is refused (it would strand receipts / make a claimed free tier
///    payable). Same-side paid→paid changes are fine.
AmendDraftResult validateTierAmend({
  required AmendableTier tier,
  required String nameText,
  required String priceText,
  required String capacityText,
}) {
  // ── name ──
  final n = nameText.trim();
  final nameError = n.isEmpty
      ? 'Name this ticket.'
      : (n.length > kMaxTierNameLength
          ? 'Keep the name under $kMaxTierNameLength characters.'
          : null);

  // ── price ──
  final pt = priceText.trim();
  int? parsedPrice;
  String? priceError;
  if (pt.isEmpty) {
    priceError = 'Set a price. Enter 0 for free.';
  } else {
    parsedPrice = parseIntField(pt);
    if (parsedPrice == null) {
      priceError = 'Whole shillings only — no decimals, commas or minus.';
    } else if (tier.isFree != (parsedPrice == 0)) {
      // Boundary crossing in either direction — the S059 partition.
      priceError = 'You can’t switch a tier between free and paid.';
    }
  }

  // ── capacity ──
  final ct = capacityText.trim();
  int? parsedCap;
  String? capacityError;
  if (ct.isEmpty) {
    // Blank means "unlimited". Only legal when the tier is ALREADY unlimited
    // (unchanged); a finite tier cannot be cleared back to unlimited (S059 gap).
    if (tier.hasFiniteCapacity) {
      capacityError = 'Capacity can’t be cleared back to unlimited.';
    }
  } else {
    parsedCap = parseIntField(ct);
    if (parsedCap == null) {
      capacityError = 'Whole number of tickets.';
    } else if (parsedCap == 0) {
      capacityError = 'A capacity of 0 sells nothing. Set at least 1.';
    } else if (parsedCap < tier.ticketsSold) {
      capacityError =
          'You’ve already sold ${tier.ticketsSold} — capacity can’t go below that.';
    }
  }

  if (nameError != null || priceError != null || capacityError != null) {
    return AmendDraftResult(
      nameError: nameError,
      priceError: priceError,
      capacityError: capacityError,
    );
  }

  // ── diff (clean) — only changed fields are sent ──
  return AmendDraftResult(
    diff: TierAmendDiff(
      name: n != tier.name ? n : null,
      priceUgx: parsedPrice != tier.priceUgx ? parsedPrice : null,
      // Blank is only reachable here on an already-unlimited tier ⇒ unchanged.
      capacity: (ct.isNotEmpty && parsedCap != tier.capacity) ? parsedCap : null,
    ),
  );
}

/// Where an [AmendRow] is in its per-tier lifecycle on the amend screen.
enum AmendRowStatus {
  /// Showing the committed values (name · price · capacity/sold). Not editing.
  view,

  /// The inline edit form is open; the organiser is typing.
  editing,

  /// `amend_tier` is in flight for this tier. Fields disabled, primary spins.
  saving,
}

/// One tier row on the amend screen. Immutable — the controller replaces it
/// wholesale (same discipline as [TierEntry]). Holds the authoritative [tier]
/// plus, while [status] is editing/saving, the draft text and field errors.
@immutable
class AmendRow {
  const AmendRow({
    required this.tier,
    this.status = AmendRowStatus.view,
    this.nameText = '',
    this.priceText = '',
    this.capacityText = '',
    this.nameError,
    this.priceError,
    this.capacityError,
    this.rowError,
    this.rowErrorOffline = false,
  });

  final AmendableTier tier;
  final AmendRowStatus status;

  final String nameText;
  final String priceText;
  final String capacityText;

  final String? nameError;
  final String? priceError;
  final String? capacityError;

  /// A mapped, user-safe row-level `amend_tier` failure (RPC or network), or null.
  final String? rowError;
  final bool rowErrorOffline;

  bool get isEditing => status == AmendRowStatus.editing;
  bool get isSaving => status == AmendRowStatus.saving;
  bool get hasFieldErrors =>
      nameError != null || priceError != null || capacityError != null;

  /// The edit form seeded from the authoritative values: name, price as digits,
  /// capacity as digits (blank for unlimited).
  AmendRow toEditing() => AmendRow(
        tier: tier,
        status: AmendRowStatus.editing,
        nameText: tier.name,
        priceText: tier.priceUgx.toString(),
        capacityText: tier.capacity?.toString() ?? '',
      );

  /// Back to the settled view (drops any draft edits and errors).
  AmendRow toView([AmendableTier? updated]) => AmendRow(
        tier: updated ?? tier,
        status: AmendRowStatus.view,
      );

  AmendRow copyWith({
    AmendableTier? tier,
    AmendRowStatus? status,
    String? nameText,
    String? priceText,
    String? capacityText,
    String? nameError,
    String? priceError,
    String? capacityError,
    String? rowError,
    bool? rowErrorOffline,
    bool clearFieldErrors = false,
    bool clearRowError = false,
  }) {
    return AmendRow(
      tier: tier ?? this.tier,
      status: status ?? this.status,
      nameText: nameText ?? this.nameText,
      priceText: priceText ?? this.priceText,
      capacityText: capacityText ?? this.capacityText,
      nameError: clearFieldErrors ? null : (nameError ?? this.nameError),
      priceError: clearFieldErrors ? null : (priceError ?? this.priceError),
      capacityError:
          clearFieldErrors ? null : (capacityError ?? this.capacityError),
      rowError: clearRowError ? null : (rowError ?? this.rowError),
      rowErrorOffline:
          clearRowError ? false : (rowErrorOffline ?? this.rowErrorOffline),
    );
  }
}

/// The amend screen's state (F017). The initial DB read's loading/error live
/// here; once loaded, [rows] carries one [AmendRow] per active own tier.
@immutable
class TierAmendState {
  const TierAmendState({
    this.loading = true,
    this.loadError,
    this.loadErrorOffline = false,
    this.rows = const [],
  });

  /// True until the first `gathering_tier` read resolves (or fails).
  final bool loading;

  /// A mapped, user-safe message for a FAILED initial read (null on success).
  final String? loadError;
  final bool loadErrorOffline;

  final List<AmendRow> rows;

  bool get hasLoadError => loadError != null;

  TierAmendState copyWith({
    bool? loading,
    String? loadError,
    bool clearLoadError = false,
    bool? loadErrorOffline,
    List<AmendRow>? rows,
  }) {
    return TierAmendState(
      loading: loading ?? this.loading,
      loadError: clearLoadError ? null : (loadError ?? this.loadError),
      loadErrorOffline:
          clearLoadError ? false : (loadErrorOffline ?? this.loadErrorOffline),
      rows: rows ?? this.rows,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// "YOUR GATHERINGS" RECOVERY READ (Hosting A2, F014) — the organiser-side render
// of `list_my_gatherings()` (S052). ONE row per the caller's own gathering,
// render-ready. Recovery surface, NOT a dashboard (ADR-027 scope fence): no
// counts, no revenue, no edit/delete — just enough to find a gathering and
// finish going live.
// ─────────────────────────────────────────────────────────────────────────────

/// Which visual section a gathering sits in on the "Your gatherings" list. The
/// server already returns rows ordered live → upcoming → draft → past (RPC
/// contract §6); this is the *label* the client renders headers off, derived
/// from the SAME fields, never a client re-sort (the contract forbids re-sorting).
enum MyGatheringSection {
  /// status == LIVE — the coral moment, right now.
  live,

  /// PUBLISHED/ACTIVE and not yet elapsed — on the feed, ahead.
  upcoming,

  /// status == DRAFT — even if its date has passed (an orphaned draft must
  /// surface for recovery, never be buried in "past"). This is the crash-recovery
  /// case the whole surface exists for.
  draft,

  /// ENDED/CLOSED/CANCELLED, or a PUBLISHED/ACTIVE whose end has elapsed.
  past,
}

extension MyGatheringSectionX on MyGatheringSection {
  /// The section header shown above the group. Live gets the coral accent
  /// (BandHeader `live: true`) — the one place coral appears off a live card and
  /// still meaning "live" (Colour-as-Information).
  String get header => switch (this) {
        MyGatheringSection.live => 'Live now',
        MyGatheringSection.upcoming => 'Upcoming',
        MyGatheringSection.draft => 'Drafts',
        MyGatheringSection.past => 'Past',
      };
}

/// One row of the organiser's own gatherings (from `list_my_gatherings()`).
/// Immutable and render-ready: the screen never sees a raw RPC map.
@immutable
class MyGathering {
  const MyGathering({
    required this.id,
    required this.title,
    required this.status,
    required this.startsAt,
    required this.endsAt,
    required this.venueName,
    required this.tierCount,
  });

  final String id;
  final String title;

  /// One of DRAFT/PUBLISHED/ACTIVE/LIVE/ENDED/CLOSED/CANCELLED (the RPC's branch
  /// key). Kept as the raw server token — the pill maps it to words, the section
  /// derivation maps it to a bucket; nothing re-interprets it.
  final String status;

  final DateTime startsAt;
  final DateTime endsAt;

  /// Null when the gathering has no venue (venue is optional) — render a neutral
  /// placeholder, never fabricate a name (RPC contract).
  final String? venueName;

  /// Count of the organiser's own active ticket tiers (vendor tiers excluded).
  /// `0` is a real, honest state (a live gathering with no tier yet — the R1
  /// recovery case), not an error.
  final int tierCount;

  /// True when tapping the row should resume the §5C Ready recovery flow (the
  /// [Go Live] path is still meaningful). A LIVE gathering is already live and a
  /// terminal one is done — those route to the public reader instead.
  bool get isRecoverable =>
      status == 'DRAFT' || status == 'PUBLISHED' || status == 'ACTIVE';

  /// True when the organiser can amend this gathering's ticket tiers (F017 —
  /// [amend_tier]). Offered only when the gathering HAS ≥1 own tier and is NOT
  /// terminal: a fix to the listed price/capacity is meaningful only while the
  /// gathering can still sell. A 0-tier gathering has nothing to amend (create a
  /// tier via the go-live/recovery flow instead); a terminal one (ENDED/CLOSED/
  /// CANCELLED) sells nothing further. Recovery-surface scope (ADR-027): this
  /// fixes YOUR OWN gathering, it is not a dashboard.
  bool get canManageTiers =>
      tierCount > 0 &&
      status != 'ENDED' &&
      status != 'CLOSED' &&
      status != 'CANCELLED';

  /// True when the organiser can add/replace this gathering's poster (F024 · A-08).
  /// A poster is enrichment on a gathering that can still be attended, so it is
  /// offered for any NON-terminal gathering (DRAFT through LIVE) and withheld once
  /// it's ENDED/CLOSED/CANCELLED (nothing left to advertise).
  bool get canAddPoster =>
      status != 'ENDED' && status != 'CLOSED' && status != 'CANCELLED';

  /// True when the organiser can set up a scanner gate for this gathering (F027 ·
  /// §10.2). Offered once there is something to scan — the gathering has ≥1 own
  /// ticket tier — and it is LIVE (doors now) or upcoming (PUBLISHED/ACTIVE, so
  /// the organiser can prep the gate before doors). A DRAFT has nothing to scan; a
  /// terminal gathering's door is done. The gate itself is created server-side on
  /// the hand-off screen, not here.
  bool get canSetUpGate =>
      tierCount > 0 &&
      (status == 'LIVE' || status == 'PUBLISHED' || status == 'ACTIVE');

  /// True when the CURRENT poster can be read back (via `gathering_detail`, the only
  /// client-visible read of `poster_object_path`): a discoverable, non-DRAFT
  /// gathering. A DRAFT returns no row there — the poster surface opens in add mode.
  bool get isDiscoverable =>
      status == 'PUBLISHED' || status == 'ACTIVE' || status == 'LIVE';

  /// Decode one `list_my_gatherings` row. Tolerant of the two shapes a
  /// timestamp/int can arrive in from PostgREST (string vs already-typed).
  factory MyGathering.fromRow(Map<String, dynamic> r) {
    return MyGathering(
      id: r['id'] as String,
      title: (r['title'] as String?) ?? 'Untitled',
      status: (r['status'] as String?) ?? 'DRAFT',
      startsAt: _parseTs(r['starts_at']),
      endsAt: _parseTs(r['ends_at']),
      venueName: r['venue_name'] as String?,
      tierCount: (r['tier_count'] as num?)?.toInt() ?? 0,
    );
  }

  /// The section this row renders under. Pure + static so it is unit-testable
  /// without pumping a widget. Mirrors the server's own bucket boundaries
  /// (contract §6) so grouping reproduces the server order, never re-sorts it.
  static MyGatheringSection sectionFor(
      String status, DateTime endsAt, DateTime now) {
    switch (status) {
      case 'LIVE':
        return MyGatheringSection.live;
      case 'DRAFT':
        // Draft always surfaces as a draft — even a past-dated orphan (recovery).
        return MyGatheringSection.draft;
      case 'PUBLISHED':
      case 'ACTIVE':
        return endsAt.isAfter(now)
            ? MyGatheringSection.upcoming
            : MyGatheringSection.past;
      default: // ENDED / CLOSED / CANCELLED
        return MyGatheringSection.past;
    }
  }

  MyGatheringSection section(DateTime now) => sectionFor(status, endsAt, now);

  static DateTime _parseTs(dynamic v) {
    if (v is DateTime) return v;
    return DateTime.tryParse(v as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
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
    this.resumed = false,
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

  /// **Recovery mode (F014).** True when this state was seeded from
  /// `list_my_gatherings` (a "Your gatherings" row tap resuming an EXISTING
  /// gathering), not built by the create flow. The §5C Ready view uses it to
  /// render honestly from only the fields the recovery read carries — it hides
  /// the Type/Medium summary rows (unknown to the recovery read) and shows the
  /// tier COUNT rather than the (absent) per-tier editor rows. Defaults false, so
  /// the create-flow Ready view is byte-identical.
  final bool resumed;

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
    bool? resumed,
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
      resumed: resumed ?? this.resumed,
    );
  }
}
