import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/secure_window.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'scanner_models.dart';
import 'scanner_providers.dart';

/// §10.2/§10.4 — the operator **entry screen** (`/scan`). The gate operator (no
/// ZUKA account needed) reaches it by opening the gate link the organiser shared
/// (`zuka://scan?s=<sessionId>`) and typing only the 6-digit PIN. The screen is a
/// security surface: screenshot-blocked (`FLAG_SECURE`) throughout.
///
/// The three failure phases render the S013 throttle contract exactly (§10.4):
/// one neutral mismatch line (never which part failed, never attempt counts), a
/// self-healing lockout line, and an offline line.
///
/// **Phase 1 lands on a placeholder once the gate is open** — the camera scan
/// screen (§10.6) is Phase 2. Opening the gate (downloading the list, honest
/// throttle copy) is fully wired here.
class ScanEntryScreen extends ConsumerStatefulWidget {
  const ScanEntryScreen({super.key, this.sessionId});

  /// The `scanner_session.id` from the gate link's `s` query param. Null/empty on
  /// a cold entry with no link — there is no manual short-code path at M0, so the
  /// screen asks for the link instead.
  final String? sessionId;

  @override
  ConsumerState<ScanEntryScreen> createState() => _ScanEntryScreenState();
}

class _ScanEntryScreenState extends ConsumerState<ScanEntryScreen> {
  final _pin = TextEditingController();

  bool get _hasSession =>
      widget.sessionId != null && widget.sessionId!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    SecureWindow.enable();
    _pin.addListener(_onPinChanged);
  }

  @override
  void dispose() {
    _pin.removeListener(_onPinChanged);
    _pin.dispose();
    SecureWindow.disable();
    super.dispose();
  }

  /// As the operator edits the PIN after a failure, clear the failure banner so
  /// the form is calm again (no lingering red while they re-type).
  void _onPinChanged() {
    final phase = ref.read(gateEntryControllerProvider).phase;
    if (phase == GateEntryPhase.mismatch ||
        phase == GateEntryPhase.lockout ||
        phase == GateEntryPhase.offline) {
      ref.read(gateEntryControllerProvider.notifier).reset();
    }
    setState(() {}); // re-evaluate the submit button's enabled state.
  }

  void _open() {
    FocusScope.of(context).unfocus();
    ref.read(gateEntryControllerProvider.notifier).openGate(
          sessionId: widget.sessionId!,
          pin: _pin.text,
        );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(gateEntryControllerProvider);
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text('Run a gate',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
      ),
      body: SafeArea(
        child: !_hasSession
            ? const _NeedLink()
            : state.isOpen
                ? _GateOpen(manifest: state.manifest!)
                : _EntryForm(
                    pin: _pin,
                    phase: state.phase,
                    onOpen: _open,
                  ),
      ),
    );
  }
}

/// Cold entry with no gate link — the honest M0 state (no manual short-code path).
class _NeedLink extends StatelessWidget {
  const _NeedLink();

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const SizedBox(height: ZukaSpacing.xxl),
        Padding(
          padding: const EdgeInsets.all(ZukaSpacing.xl),
          child: Column(
            children: [
              const Icon(Icons.qr_code_2_outlined,
                  size: 40, color: ZukaColors.ink3),
              const SizedBox(height: ZukaSpacing.md),
              Text(
                'Open the gate link your organiser shared.\n'
                'You need it — plus the PIN — to run this gate.',
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EntryForm extends StatelessWidget {
  const _EntryForm({
    required this.pin,
    required this.phase,
    required this.onOpen,
  });

  final TextEditingController pin;
  final GateEntryPhase phase;
  final VoidCallback onOpen;

  bool get _canOpen => pin.text.length == 6 && phase != GateEntryPhase.opening;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      children: [
        Text('Enter the PIN',
            style: ZukaTypography.h2.copyWith(color: ZukaColors.ink5)),
        const SizedBox(height: ZukaSpacing.xs),
        Text('The 6-digit PIN your organiser gave you.',
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4)),
        const SizedBox(height: ZukaSpacing.md),

        TextField(
          controller: pin,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          style: ZukaTypography.data.copyWith(
            fontSize: 24,
            letterSpacing: 8,
            color: ZukaColors.ink5,
          ),
          cursorColor: ZukaColors.emberGold,
          decoration: InputDecoration(
            hintText: '••••••',
            hintStyle: ZukaTypography.data
                .copyWith(fontSize: 24, letterSpacing: 8, color: ZukaColors.ink2),
            filled: true,
            fillColor: ZukaColors.ink0,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: ZukaColors.ink2),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: ZukaColors.emberGold),
            ),
          ),
        ),

        if (phase == GateEntryPhase.mismatch ||
            phase == GateEntryPhase.lockout ||
            phase == GateEntryPhase.offline) ...[
          const SizedBox(height: ZukaSpacing.md),
          _EntryBanner(phase: phase),
        ],

        const SizedBox(height: ZukaSpacing.xl),
        FilledButton(
          onPressed: _canOpen ? onOpen : null,
          style: FilledButton.styleFrom(
            backgroundColor: ZukaColors.emberGold,
            foregroundColor: ZukaColors.midnight,
            disabledBackgroundColor: ZukaColors.ink2,
            disabledForegroundColor: ZukaColors.ink3,
            minimumSize: const Size.fromHeight(52),
          ),
          child: phase == GateEntryPhase.opening
              ? const SizedBox(
                  height: 20,
                  width: 20,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: ZukaColors.midnight),
                )
              : const Text('Open the gate'),
        ),
      ],
    );
  }
}

/// The honest throttle-contract copy (§10.4) — one neutral mismatch line, the
/// self-healing lockout line, the offline line. Never reveals which part failed
/// and never shows an attempt count.
class _EntryBanner extends StatelessWidget {
  const _EntryBanner({required this.phase});
  final GateEntryPhase phase;

  @override
  Widget build(BuildContext context) {
    final (color, message) = switch (phase) {
      GateEntryPhase.lockout => (
          ZukaColors.warning,
          'Too many tries. This gate is paused for a few minutes — it unlocks on its own.',
        ),
      GateEntryPhase.offline => (
          ZukaColors.info,
          "Can't reach Kampala right now — check your connection and try again.",
        ),
      _ => (
          ZukaColors.error,
          "That code and PIN don't match an active gate.",
        ),
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color),
      ),
      child: Text(message,
          style: ZukaTypography.caption.copyWith(color: ZukaColors.ink5)),
    );
  }
}

/// Phase 1 terminus: the gate opened and the list is cached in memory. The camera
/// scan screen (§10.6) arrives in Phase 2 — this is the honest placeholder.
class _GateOpen extends StatelessWidget {
  const _GateOpen({required this.manifest});
  final GateManifest manifest;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      children: [
        const SizedBox(height: ZukaSpacing.xl),
        const Icon(Icons.check_circle_outline,
            size: 44, color: ZukaColors.success),
        const SizedBox(height: ZukaSpacing.md),
        Text('Gate open.',
            textAlign: TextAlign.center,
            style: ZukaTypography.h2.copyWith(color: ZukaColors.ink5)),
        const SizedBox(height: ZukaSpacing.xs),
        Text(
          'Gate list saved — ${manifest.ticketCount} '
          '${manifest.ticketCount == 1 ? 'ticket' : 'tickets'}. Works with no signal.',
          textAlign: TextAlign.center,
          style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
        ),
        const SizedBox(height: ZukaSpacing.lg),
        Container(
          padding: const EdgeInsets.all(ZukaSpacing.md),
          decoration: BoxDecoration(
            color: ZukaColors.ink1,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: ZukaColors.ink2),
          ),
          child: Text(
            'Scanning arrives with the camera next. The gate and its list are '
            'ready — this is where the viewfinder opens.',
            textAlign: TextAlign.center,
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
        ),
      ],
    );
  }
}
