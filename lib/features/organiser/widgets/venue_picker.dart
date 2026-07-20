import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../../app/env.dart';
import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
// The canonical Kampala centre consts (compile-time references, no provider
// instantiated) — imported rather than copied so a moved centre can't drift the
// pin-drop default out of sync with the discovery lens (RF021 reviewer LOW/MED).
import '../../discovery/discovery_providers.dart'
    show kampalaCentreLat, kampalaCentreLng;
import '../../discovery/map/location_service.dart';
import '../../discovery/map/tile_cache.dart';
import '../models.dart';
import '../organiser_providers.dart';
import '../venue_self_service.dart';
import 'form_banner.dart';
import 'form_fields.dart';
import 'zuka_button.dart';

/// Pick an existing venue from the active `venue` list (§5B), OR — when yours
/// isn't seeded — create one by pin-drop right here (F021, map-lens slice 3b:
/// "My venue isn't here"). Also the home of the minimal "Manage your venues"
/// deactivation surface. Everything is an in-sheet mode swap — no new
/// `go_router` route (in-flow discipline, F013).
class VenuePicker extends ConsumerWidget {
  const VenuePicker({
    super.key,
    required this.selected,
    required this.onSelect,
    this.error,
    this.enabled = true,
  });

  final VenueOption? selected;
  final ValueChanged<VenueOption> onSelect;
  final String? error;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasError = error != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLabel('Venue'),
        InkWell(
          onTap: enabled ? () => _openSheet(context, ref) : null,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.all(ZukaSpacing.md),
            decoration: BoxDecoration(
              color: ZukaColors.ink1,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: hasError ? ZukaColors.error : ZukaColors.ink2,
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.place_outlined, size: 18, color: ZukaColors.ink4),
                const SizedBox(width: ZukaSpacing.sm),
                Expanded(
                  child: Text(
                    selected?.name ?? 'Pick a venue',
                    style: ZukaTypography.body.copyWith(
                      color: selected == null
                          ? ZukaColors.ink3
                          : ZukaColors.ink5,
                    ),
                  ),
                ),
                Icon(Icons.expand_more, size: 20, color: ZukaColors.ink4),
              ],
            ),
          ),
        ),
        FieldError(error),
      ],
    );
  }

  Future<void> _openSheet(BuildContext context, WidgetRef ref) async {
    final picked = await showModalBottomSheet<VenueOption>(
      context: context,
      backgroundColor: ZukaColors.ink1,
      // isScrollControlled: the create sub-flow needs a tall sheet for the map.
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const _VenueSheet(),
    );
    if (picked != null) onSelect(picked);
  }
}

/// The three modes of the venue sheet. `pick` is the default (choose a seeded
/// venue); `create` runs the pin-drop create-venue flow; `manage` is the
/// deactivation list.
enum _SheetMode { pick, create, manage }

class _VenueSheet extends ConsumerStatefulWidget {
  const _VenueSheet();

  @override
  ConsumerState<_VenueSheet> createState() => _VenueSheetState();
}

class _VenueSheetState extends ConsumerState<_VenueSheet> {
  _SheetMode _mode = _SheetMode.pick;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: ZukaSpacing.md),
        child: switch (_mode) {
          _SheetMode.pick => _PickView(
              onCreate: () {
                // Fresh flow every open — never leak a half-typed venue.
                ref.invalidate(venueCreateControllerProvider);
                setState(() => _mode = _SheetMode.create);
              },
              onManage: () {
                ref.invalidate(myVenuesControllerProvider);
                setState(() => _mode = _SheetMode.manage);
              },
            ),
          _SheetMode.create => _CreateVenueFlow(
              onCancel: () => setState(() => _mode = _SheetMode.pick),
            ),
          _SheetMode.manage => _ManageVenues(
              onBack: () => setState(() => _mode = _SheetMode.pick),
            ),
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PICK — the seeded venue list + the two F021 entries. The create/manage entries
// show in EVERY list state (loading/error/empty/data) — the empty case is
// exactly the gap this session closes: an organiser whose venue isn't listed.
// ─────────────────────────────────────────────────────────────────────────────
class _PickView extends ConsumerWidget {
  const _PickView({required this.onCreate, required this.onManage});

  final VoidCallback onCreate;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(venuesProvider);
    // F021-R1 — "Manage your venues" is gated on the organiser actually owning
    // ≥1 of their own ACTIVE venues (design doc §16.2/§16.12: hidden entirely
    // when there is nothing to manage — "never a dead row"). `rows` is empty
    // while the creator-scoped read is still in flight, so a brand-new
    // organiser never sees the row flash in and then vanish.
    final hasOwnVenues = ref.watch(myVenuesControllerProvider).rows.isNotEmpty;
    final maxH = MediaQuery.of(context).size.height * 0.6;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              ZukaSpacing.md, 0, ZukaSpacing.md, ZukaSpacing.sm),
          child: Text('Where is it?',
              style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: async.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(ZukaSpacing.xl),
              child: Center(
                child: CircularProgressIndicator(color: ZukaColors.emberGold),
              ),
            ),
            error: (_, _) => Padding(
              padding: const EdgeInsets.all(ZukaSpacing.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    "Couldn’t load venues — check your connection.",
                    textAlign: TextAlign.center,
                    style:
                        ZukaTypography.body.copyWith(color: ZukaColors.ink4),
                  ),
                  const SizedBox(height: ZukaSpacing.md),
                  OutlinedButton(
                    onPressed: () => ref.invalidate(venuesProvider),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
            data: (venues) => venues.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(ZukaSpacing.xl),
                    child: Text(
                      'No venues listed yet — add yours below.',
                      textAlign: TextAlign.center,
                      style:
                          ZukaTypography.body.copyWith(color: ZukaColors.ink4),
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: venues.length,
                    itemBuilder: (_, i) => ListTile(
                      title: Text(
                        venues[i].name,
                        style: ZukaTypography.body
                            .copyWith(color: ZukaColors.ink5),
                      ),
                      leading:
                          Icon(Icons.place_outlined, color: ZukaColors.ink4),
                      onTap: () => Navigator.of(context).pop(venues[i]),
                    ),
                  ),
          ),
        ),
        const Divider(color: ZukaColors.ink2, height: ZukaSpacing.lg),
        // F021 — the venue-creation entry. This is the row the picker's own doc
        // comment used to flag as "a flagged dependency, not a path this session
        // builds"; this session builds it.
        _SheetEntry(
          icon: Icons.add_location_alt_outlined,
          label: "My venue isn’t here",
          onTap: onCreate,
        ),
        if (hasOwnVenues)
          _SheetEntry(
            icon: Icons.edit_location_alt_outlined,
            label: 'Manage your venues',
            onTap: onManage,
          ),
      ],
    );
  }
}

/// A tappable entry row (emberGold accent) at the foot of the pick view.
class _SheetEntry extends StatelessWidget {
  const _SheetEntry({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: ZukaColors.emberGold),
      title: Text(label,
          style: ZukaTypography.body.copyWith(color: ZukaColors.emberGold)),
      onTap: onTap,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CREATE — the pin-drop create-venue flow. Switches on the controller phase:
// locating (map) → naming (name+address form) → done (pop with the new venue).
// ─────────────────────────────────────────────────────────────────────────────
class _CreateVenueFlow extends ConsumerWidget {
  const _CreateVenueFlow({required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Success → pop the whole sheet with the created venue (selects it in the
    // create form, zero navigation away from GoLiveScreen).
    ref.listen(venueCreateControllerProvider.select((s) => s.created),
        (_, created) {
      if (created != null) Navigator.of(context).pop(created);
    });

    final phase =
        ref.watch(venueCreateControllerProvider.select((s) => s.phase));
    return switch (phase) {
      VenueCreatePhase.locating => _VenuePinMap(onCancel: onCancel),
      // naming / submitting / done all render the form (done pops via the
      // listener above before a frame paints).
      _ => _VenueNameForm(onBackToMap: () =>
          ref.read(venueCreateControllerProvider.notifier).backToMap()),
    };
  }
}

/// Kampala metro centre — the SAME canonical consts the discovery map lens uses
/// (`discovery_providers.kampalaCentreLat/Lng`), referenced not copied so the
/// pin-drop default stays in lockstep if the centre ever moves. The SHARED,
/// non-trivial map infra (tiles + location) is reused directly below.
final _kampalaCentre = LatLng(kampalaCentreLat, kampalaCentreLng);

/// Mapbox dark raster tiles — the same Static Tiles API + dark style the
/// discovery map lens uses (ADR-033). Empty token → 404 → blank canvas, the
/// crosshair + confirm still work (pin capture never depends on tiles).
const _mapboxDarkStyle = 'mapbox/dark-v11';
String get _venueTileUrl =>
    'https://api.mapbox.com/styles/v1/$_mapboxDarkStyle/tiles/256/{z}/{x}/{y}'
    '?access_token=${Env.mapboxToken}';

const double _venueOpenZoom = 14; // street-level — pin precision
const double _venueMinZoom = 11; // tiles clamped z11–z17 (ADR-033)
const double _venueMaxZoom = 17;
const double _venueLocatedZoom = 16;

/// The pin-drop map. A FIXED centre crosshair — the map moves under a stationary
/// pin, and "Confirm this spot" captures the map centre. No draggable marker to
/// wrestle on a 2GB device; the same `flutter_map` + Mapbox tiles + cache as
/// discovery, Kampala default camera, opt-in "Use my location".
class _VenuePinMap extends ConsumerStatefulWidget {
  const _VenuePinMap({required this.onCancel});

  final VoidCallback onCancel;

  @override
  ConsumerState<_VenuePinMap> createState() => _VenuePinMapState();
}

class _VenuePinMapState extends ConsumerState<_VenuePinMap> {
  final MapController _controller = MapController();
  bool _locating = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _useMyLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    final loc = await LocationService.currentLatLng(); // triggers the OS prompt
    if (!mounted) return;
    setState(() => _locating = false);
    if (loc != null) _controller.move(loc, _venueLocatedZoom);
  }

  void _confirm() {
    final centre = _controller.camera.center;
    ref
        .read(venueCreateControllerProvider.notifier)
        .confirmLocation(centre.latitude, centre.longitude);
    // F021-R2 — design doc §16.10: a screen reader gets an EVENT on confirm,
    // not a silent geo change it has no way to observe. (`announce` is
    // deprecated on this Flutter; `sendAnnouncement` is the view-scoped form.)
    SemanticsService.sendAnnouncement(
        View.of(context), 'Spot confirmed', TextDirection.ltr);
  }

  @override
  Widget build(BuildContext context) {
    final locationError = ref
        .watch(venueCreateControllerProvider.select((s) => s.locationError));
    final h = MediaQuery.of(context).size.height * 0.8;
    return SizedBox(
      height: h,
      child: Column(
        children: [
          _FlowHeader(
            title: 'Where’s your venue?',
            onBack: widget.onCancel,
            backLabel: 'Venues',
          ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                FlutterMap(
                  mapController: _controller,
                  options: MapOptions(
                    initialCenter: _kampalaCentre,
                    initialZoom: _venueOpenZoom,
                    minZoom: _venueMinZoom,
                    maxZoom: _venueMaxZoom,
                    backgroundColor: ZukaColors.midnight,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: _venueTileUrl,
                      tileProvider: ZukaTileProvider(),
                      userAgentPackageName: 'com.zuka.app',
                      minZoom: _venueMinZoom,
                      maxZoom: _venueMaxZoom,
                      evictErrorTileStrategy:
                          EvictErrorTileStrategy.notVisible,
                    ),
                  ],
                ),
                // Fixed centre crosshair — the pin's tip marks the exact map
                // centre (lifted by half its height so the point, not the body,
                // sits on centre).
                const Center(child: _CentrePin()),
                Positioned(
                  top: ZukaSpacing.md,
                  right: ZukaSpacing.md,
                  child: _UseMyLocationChip(
                      locating: _locating, onTap: _useMyLocation),
                ),
                if (locationError != null)
                  Positioned(
                    left: ZukaSpacing.md,
                    right: ZukaSpacing.md,
                    bottom: ZukaSpacing.md,
                    child: _MapNotice(message: locationError),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(ZukaSpacing.lg),
            child: Column(
              children: [
                Text(
                  'Move the map so the pin sits on your venue.',
                  textAlign: TextAlign.center,
                  style: ZukaTypography.caption
                      .copyWith(color: ZukaColors.ink4),
                ),
                const SizedBox(height: ZukaSpacing.sm),
                ZukaButton(label: 'Confirm this spot', onPressed: _confirm),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The stationary drop-pin at the map centre.
class _CentrePin extends StatelessWidget {
  const _CentrePin();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      // F021-R2 — the full instructional label the design doc §16.10 specs; the
      // reticle is the one control a non-visual user cannot infer from shape.
      label: 'Venue location. Pan the map to position the pin, then confirm.',
      child: Transform.translate(
        // Lift so the pointed tip lands on the exact centre pixel.
        offset: const Offset(0, -18),
        child: const Icon(Icons.place, size: 40, color: ZukaColors.emberGold,
            shadows: [Shadow(color: Colors.black54, blurRadius: 6)]),
      ),
    );
  }
}

/// "Use my location" chip — the ONLY thing that asks the OS permission, on tap
/// only (ADR-033 Decision #4), reusing the discovery [LocationService].
class _UseMyLocationChip extends StatelessWidget {
  const _UseMyLocationChip({required this.locating, required this.onTap});

  final bool locating;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZukaColors.ink1,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: locating ? null : onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: ZukaSpacing.md,
            vertical: ZukaSpacing.sm,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: ZukaColors.ink2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (locating)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: ZukaColors.emberGold),
                )
              else
                Icon(Icons.my_location, size: 14, color: ZukaColors.ink4),
              const SizedBox(width: ZukaSpacing.xs),
              Text('Use my location',
                  style: ZukaTypography.caption
                      .copyWith(color: ZukaColors.ink4)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small notice banner over the map (the out-of-Uganda rejection).
class _MapNotice extends StatelessWidget {
  const _MapNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ZukaColors.warning),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded,
              size: 18, color: ZukaColors.warning),
          const SizedBox(width: ZukaSpacing.sm),
          Expanded(
            child: Text(message,
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink5)),
          ),
        ],
      ),
    );
  }
}

/// The name + optional-address mini-form (still inside the sheet). Calls
/// `create_venue`; the banner surfaces the mapped bbox / rate-limit / collision
/// failures; success pops the sheet with the new venue (via the flow's listener).
class _VenueNameForm extends ConsumerStatefulWidget {
  const _VenueNameForm({required this.onBackToMap});

  final VoidCallback onBackToMap;

  @override
  ConsumerState<_VenueNameForm> createState() => _VenueNameFormState();
}

class _VenueNameFormState extends ConsumerState<_VenueNameForm> {
  final _name = TextEditingController();
  final _address = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  void _submit() {
    ref.read(venueCreateControllerProvider.notifier).submit(
          name: _name.text,
          addressText: _address.text,
        );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(venueCreateControllerProvider);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: ZukaSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _FlowHeader(
            title: 'Name your venue',
            onBack: state.submitting ? null : widget.onBackToMap,
            backLabel: 'Map',
          ),
          const SizedBox(height: ZukaSpacing.md),
          if (state.bannerError != null)
            FormBanner(message: state.bannerError!, offline: state.bannerOffline),
          ZukaTextField(
            label: 'Venue name',
            controller: _name,
            hint: 'e.g. Sipi Sunset Lounge',
            error: state.nameError,
            enabled: !state.submitting,
            maxLength: kMaxVenueNameLength,
            onChanged: (_) =>
                ref.read(venueCreateControllerProvider.notifier).clearNameError(),
          ),
          const SizedBox(height: ZukaSpacing.md),
          ZukaTextField(
            label: 'Address (optional)',
            controller: _address,
            hint: 'Street, area — helps people find it',
            enabled: !state.submitting,
          ),
          const SizedBox(height: ZukaSpacing.lg),
          ZukaButton(
            label: 'Create venue',
            loading: state.submitting,
            onPressed: _submit,
          ),
          const SizedBox(height: ZukaSpacing.md),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// MANAGE — the creator-scoped deactivation list. Own active venues; each row can
// be deactivated behind a confirm dialog (ADR-014: revocation is human).
// ─────────────────────────────────────────────────────────────────────────────
class _ManageVenues extends ConsumerWidget {
  const _ManageVenues({required this.onBack});

  final VoidCallback onBack;

  Future<void> _confirmDeactivate(
      BuildContext context, WidgetRef ref, MyVenue v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: ZukaColors.ink1,
        title: Text('Deactivate ${v.name}?',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
        content: Text(
          'It’ll be removed from your venue picker. Past gatherings keep it; '
          'you can’t deactivate it while a live or upcoming gathering still '
          'uses it.',
          style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(false),
            child: Text('Keep it',
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(true),
            child: Text('Deactivate',
                style: ZukaTypography.body.copyWith(color: ZukaColors.error)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(myVenuesControllerProvider.notifier).deactivate(v.id);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(myVenuesControllerProvider);
    final ctrl = ref.read(myVenuesControllerProvider.notifier);
    final maxH = MediaQuery.of(context).size.height * 0.7;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: ZukaSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _FlowHeader(
            title: 'Your venues',
            onBack: onBack,
            backLabel: 'Venues',
          ),
          const SizedBox(height: ZukaSpacing.sm),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxH),
            child: _body(context, ref, state, ctrl),
          ),
          const SizedBox(height: ZukaSpacing.md),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, MyVenuesState state,
      MyVenuesController ctrl) {
    if (state.loading) {
      return const Padding(
        padding: EdgeInsets.all(ZukaSpacing.xl),
        child: Center(
            child: CircularProgressIndicator(color: ZukaColors.emberGold)),
      );
    }
    if (state.hasLoadError) {
      return Padding(
        padding: const EdgeInsets.all(ZukaSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(state.loadError!,
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4)),
            const SizedBox(height: ZukaSpacing.md),
            OutlinedButton(
                onPressed: ctrl.reload, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (state.rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(ZukaSpacing.lg),
        child: Text(
          'You haven’t added any venues yet. Create one from “My venue isn’t '
          'here”.',
          textAlign: TextAlign.center,
          style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
        ),
      );
    }
    return ListView.builder(
      shrinkWrap: true,
      itemCount: state.rows.length,
      itemBuilder: (_, i) => _VenueManageTile(
        row: state.rows[i],
        onDeactivate: () =>
            _confirmDeactivate(context, ref, state.rows[i].venue),
      ),
    );
  }
}

class _VenueManageTile extends StatelessWidget {
  const _VenueManageTile({required this.row, required this.onDeactivate});

  final MyVenueRow row;
  final VoidCallback onDeactivate;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.place_outlined, color: ZukaColors.ink4),
          title: Text(row.venue.name,
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink5)),
          subtitle: row.venue.addressText == null
              ? null
              : Text(row.venue.addressText!,
                  style: ZukaTypography.caption
                      .copyWith(color: ZukaColors.ink3)),
          trailing: row.deactivating
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: ZukaColors.emberGold),
                )
              : TextButton(
                  onPressed: onDeactivate,
                  child: Text('Deactivate',
                      style: ZukaTypography.caption
                          .copyWith(color: ZukaColors.error)),
                ),
        ),
        if (row.error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: ZukaSpacing.sm),
            child: Text(row.error!,
                style: ZukaTypography.caption.copyWith(
                    color: row.errorOffline
                        ? ZukaColors.info
                        : ZukaColors.warning)),
          ),
      ],
    );
  }
}

/// A back-row header shared by the create/manage sub-views: a chevron-back to the
/// previous mode plus the section title.
class _FlowHeader extends StatelessWidget {
  const _FlowHeader({
    required this.title,
    required this.onBack,
    required this.backLabel,
  });

  final String title;

  /// Null disables the back affordance (e.g. mid-submit).
  final VoidCallback? onBack;
  final String backLabel;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        TextButton.icon(
          onPressed: onBack,
          icon: const Icon(Icons.chevron_left, size: 20),
          label: Text(backLabel),
          style: TextButton.styleFrom(foregroundColor: ZukaColors.ink4),
        ),
        const SizedBox(width: ZukaSpacing.xs),
        Expanded(
          child: Text(title,
              textAlign: TextAlign.right,
              style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
        ),
      ],
    );
  }
}
