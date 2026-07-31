import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/secure_window.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../organiser/models.dart';
import 'scanner_links.dart';
import 'scanner_models.dart';
import 'scanner_providers.dart';

/// §10.2/§10.3 — the organiser **hand-off screen** (`/host/gate`). Reached from a
/// "Your gatherings" row's [Set up gate] action. On entry it sets up a gate
/// (generate PIN → `create_scanner_session` → `generate_scanner_manifest` +
/// confirming download) and presents the shareable gate link + the PIN
/// (hold-to-reveal, shown once) so the organiser can hand the door to anyone.
///
/// **A security surface (§10.3):** screenshot-blocked (`FLAG_SECURE`) the whole
/// time it is shown; the PIN is never persisted and only revealed on an explicit
/// press-and-hold. [Close this gate] (RF070) revokes the session server-side.
class GateHandoffScreen extends ConsumerStatefulWidget {
  const GateHandoffScreen({super.key, required this.gathering});

  final MyGathering gathering;

  @override
  ConsumerState<GateHandoffScreen> createState() => _GateHandoffScreenState();
}

class _GateHandoffScreenState extends ConsumerState<GateHandoffScreen> {
  @override
  void initState() {
    super.initState();
    // Security surface — block screenshots/recents while any code+PIN is on screen.
    SecureWindow.enable();
    // Set the gate up once, after first frame (a provider mutation can't run in
    // build/initState directly). Commit-once lives in the controller.
    WidgetsBinding.instance.addPostFrameCallback((_) => _setUp());
  }

  @override
  void dispose() {
    // Leave the rest of the app un-secured once this surface is gone.
    SecureWindow.disable();
    super.dispose();
  }

  void _setUp() {
    ref
        .read(gateSetupControllerProvider(widget.gathering.id).notifier)
        .setUpGate(title: widget.gathering.title);
  }

  Future<void> _closeGate() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ZukaColors.ink1,
        title: Text('Close this gate?',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
        content: Text(
          'The gate link and PIN stop working immediately, on every device that '
          'scans online. Do this if they may have leaked, or when the night is done.',
          style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Keep open',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: ZukaColors.error,
              foregroundColor: ZukaColors.ink5,
            ),
            child: const Text('Close the gate'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final ok = await ref
        .read(gateSetupControllerProvider(widget.gathering.id).notifier)
        .closeGate();
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).maybePop();
      _snack('Gate closed — the link and PIN no longer work.');
    } else {
      _snack("Couldn't close the gate — check your connection and try again.");
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: ZukaTypography.caption),
        backgroundColor: ZukaColors.ink2,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(gateSetupControllerProvider(widget.gathering.id));
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text('Set up gate',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
      ),
      body: SafeArea(
        child: switch (state.phase) {
          GateSetupPhase.ready => _HandoffCard(
              session: state.session!,
              onCopyLink: _copyLink,
              onCloseGate: _closeGate,
            ),
          GateSetupPhase.error => _SetupError(
              message: state.error ?? 'Something went wrong — try again.',
              onRetry: _setUp,
            ),
          // idle (pre-first-frame) and creating both read as "setting up".
          _ => const _SettingUp(),
        },
      ),
    );
  }

  void _copyLink(GateSession session) {
    Clipboard.setData(ClipboardData(text: buildGateLink(session.sessionId)));
    _snack('Gate link copied — paste it to your gate person. Send the PIN separately.');
  }
}

/// Shown when `/host/gate` is reached without a gathering in `extra` (an in-app
/// action only, never a deep link — mirrors PosterEditorUnavailable). Honest, not
/// blank.
class GateHandoffUnavailable extends StatelessWidget {
  const GateHandoffUnavailable({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text('Set up gate',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(ZukaSpacing.xl),
          child: Text(
            'Open this from one of your gatherings to set up its gate.',
            textAlign: TextAlign.center,
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
          ),
        ),
      ),
    );
  }
}

class _SettingUp extends StatelessWidget {
  const _SettingUp();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: ZukaColors.emberGold),
          const SizedBox(height: ZukaSpacing.md),
          Text('Setting up your gate…',
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink4)),
        ],
      ),
    );
  }
}

class _SetupError extends StatelessWidget {
  const _SetupError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const SizedBox(height: ZukaSpacing.xxl),
        Padding(
          padding: const EdgeInsets.all(ZukaSpacing.xl),
          child: Column(
            children: [
              const Icon(Icons.error_outline, size: 40, color: ZukaColors.ink3),
              const SizedBox(height: ZukaSpacing.md),
              Text(message,
                  textAlign: TextAlign.center,
                  style: ZukaTypography.body.copyWith(color: ZukaColors.ink4)),
              const SizedBox(height: ZukaSpacing.md),
              OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
            ],
          ),
        ),
      ],
    );
  }
}

/// The populated hand-off: gate link (copyable) + PIN (hold-to-reveal, once).
class _HandoffCard extends StatefulWidget {
  const _HandoffCard({
    required this.session,
    required this.onCopyLink,
    required this.onCloseGate,
  });

  final GateSession session;
  final void Function(GateSession) onCopyLink;
  final Future<void> Function() onCloseGate;

  @override
  State<_HandoffCard> createState() => _HandoffCardState();
}

class _HandoffCardState extends State<_HandoffCard> {
  bool _pinRevealed = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final monoBig = ZukaTypography.data.copyWith(
      fontSize: 24,
      letterSpacing: 4,
      color: ZukaColors.ink5,
    );
    return ListView(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      children: [
        Text('Your gate is ready.',
            style: ZukaTypography.h2.copyWith(color: ZukaColors.ink5)),
        const SizedBox(height: ZukaSpacing.xs),
        Text(s.gatheringTitle,
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4)),
        const SizedBox(height: ZukaSpacing.sm),
        Text(
          'Give the gate link and PIN to whoever runs your gate. Anyone with both '
          'can scan tickets for this gathering — share them like keys.',
          style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
        ),
        const SizedBox(height: ZukaSpacing.md),

        // GATE LINK — a display reference + copy affordance.
        _Box(
          label: 'GATE LINK',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(gateReference(s.sessionId), style: monoBig),
              const SizedBox(height: ZukaSpacing.sm),
              OutlinedButton.icon(
                onPressed: () => widget.onCopyLink(s),
                icon: const Icon(Icons.link, size: 18, color: ZukaColors.emberGold),
                label: Text('Copy gate link',
                    style: ZukaTypography.caption
                        .copyWith(color: ZukaColors.emberGold)),
              ),
            ],
          ),
        ),
        const SizedBox(height: ZukaSpacing.sm),

        // PIN — hold-to-reveal, shown once.
        _Box(
          label: 'PIN — HOLD TO REVEAL',
          child: GestureDetector(
            // A genuine HOLD, not a tap — a stray brush must never flash the
            // PIN on a security surface. Matches the label's promise and gives
            // one confirming tick at the moment it actually opens.
            onLongPressStart: (_) {
              setState(() => _pinRevealed = true);
              HapticFeedback.selectionClick();
            },
            onLongPressEnd: (_) => setState(() => _pinRevealed = false),
            onLongPressCancel: () => setState(() => _pinRevealed = false),
            behavior: HitTestBehavior.opaque,
            child: Row(
              children: [
                Text(
                  _pinRevealed ? s.pin : '••••••',
                  style: monoBig.copyWith(
                    color: _pinRevealed ? ZukaColors.ink5 : ZukaColors.ink3,
                  ),
                ),
                const SizedBox(width: ZukaSpacing.sm),
                Icon(
                  _pinRevealed ? Icons.visibility : Icons.visibility_off,
                  size: 18,
                  color: ZukaColors.ink3,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: ZukaSpacing.sm),

        Text(
          'Share these like keys — and if they leak, close the gate to cut them off.',
          style: ZukaTypography.micro.copyWith(color: ZukaColors.ink3),
        ),
        const SizedBox(height: ZukaSpacing.md),

        // Gate-list confirmation (manifest-at-setup).
        Row(
          children: [
            const Icon(Icons.offline_pin_outlined,
                size: 16, color: ZukaColors.success),
            const SizedBox(width: ZukaSpacing.xs),
            Expanded(
              child: Text(
                s.ticketCount != null
                    ? 'Gate list saved — ${s.ticketCount} ${s.ticketCount == 1 ? 'ticket' : 'tickets'}. The gate works with no signal.'
                    : 'Gate list saved. The gate works with no signal.',
                style: ZukaTypography.micro.copyWith(color: ZukaColors.ink4),
              ),
            ),
          ],
        ),
        const SizedBox(height: ZukaSpacing.xl),

        OutlinedButton(
          onPressed: widget.onCloseGate,
          style: OutlinedButton.styleFrom(
            foregroundColor: ZukaColors.error,
            side: const BorderSide(color: ZukaColors.ink2),
          ),
          child: const Text('Close this gate'),
        ),
      ],
    );
  }
}

/// A labelled dashed box (matches the A-07 "pinbox" idiom).
class _Box extends StatelessWidget {
  const _Box({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink0,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: ZukaTypography.micro.copyWith(color: ZukaColors.ink3)),
          const SizedBox(height: ZukaSpacing.xs),
          child,
        ],
      ),
    );
  }
}
