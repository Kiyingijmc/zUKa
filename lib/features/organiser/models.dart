import 'package:flutter/foundation.dart';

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

  GoLiveState copyWith({
    GoLivePhase? phase,
    String? gatheringId,
    String? title,
    String? bannerError,
    bool clearBanner = false,
    bool? isOfflineError,
  }) {
    return GoLiveState(
      phase: phase ?? this.phase,
      gatheringId: gatheringId ?? this.gatheringId,
      title: title ?? this.title,
      bannerError: clearBanner ? null : (bannerError ?? this.bannerError),
      isOfflineError: isOfflineError ?? this.isOfflineError,
    );
  }
}
