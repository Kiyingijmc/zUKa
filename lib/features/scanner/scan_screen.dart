import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'scanner_models.dart';
import 'scanner_providers.dart';

/// §10.6 — the operator **scan screen**. Full-screen camera, torch, one verdict
/// card per scan. Reached once the gate is open (from [ScanEntryScreen]); the
/// operator PIN (which opened the gate) authenticates each `check_in_ticket`.
///
/// **One result at a time (§10.10):** camera frames feed the [ScanController]
/// only while it is idle; a checking/result state ignores new detections until
/// the operator taps to dismiss the card. The verdict WORD is the signal
/// (display size, full-bleed state colour — the A-07 operator-screen exception).
///
/// **Phase-2 scope:** online check-in only. The `ticket_ref` on the card and the
/// typed-ref fallback are deferred (backend follow-ups — `check_in_ticket`
/// returns no `ticket_ref` and takes only the `qr_token`); a valid admit shows
/// the check-in time instead. Offline-accepted (§10.7) is Phase 3.
class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key, required this.pin, required this.manifest});

  final String pin;
  final GateManifest manifest;

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> {
  final MobileScannerController _camera = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.normal,
  );

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    // One result at a time — ignore frames while checking or showing a verdict.
    if (ref.read(scanControllerProvider).phase != ScanPhase.idle) return;
    final raw =
        capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue;
    if (raw == null || raw.isEmpty) return;
    ref
        .read(scanControllerProvider.notifier)
        .onDetect(qrToken: raw, pin: widget.pin);
  }

  @override
  Widget build(BuildContext context) {
    // Haptic verdict channel: one class-distinct pulse per verdict ARRIVAL
    // (ref.listen fires on state transition, never on rebuild). The channel is
    // deliberately binary — admit = medium, everything-else = heavy — so the
    // operator's hand learns "go" vs "stop" without reading in gate noise/glare.
    // Feedback, not motion: no reduce-motion gate, and the card itself still
    // mounts with zero entrance animation (§10.6 / A-07).
    ref.listen(scanControllerProvider, (previous, next) {
      if (next.phase != ScanPhase.result || next.verdict == null) return;
      if (previous?.phase == ScanPhase.result) return;
      if (next.verdict == ScanVerdict.valid) {
        HapticFeedback.mediumImpact();
      } else {
        HapticFeedback.heavyImpact();
      }
    });
    final scan = ref.watch(scanControllerProvider);
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _camera,
            onDetect: _onDetect,
            errorBuilder: (context, error) => _CameraUnavailable(error: error),
            fit: BoxFit.cover,
          ),
          SafeArea(
            child: _TopBar(
              camera: _camera,
              ticketCount: widget.manifest.ticketCount,
              onClose: () => Navigator.of(context).maybePop(),
            ),
          ),
          if (scan.isBusy) const _CheckingScrim(),
          if (scan.showingResult && scan.verdict != null)
            ScanVerdictCard(
              verdict: scan.verdict!,
              checkedInAt: scan.checkedInAt,
              onNext: () => ref.read(scanControllerProvider.notifier).next(),
            ),
        ],
      ),
    );
  }
}

/// The gate top bar: how many tickets on the list, a torch toggle, and close.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.camera,
    required this.ticketCount,
    required this.onClose,
  });

  final MobileScannerController camera;
  final int ticketCount;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(ZukaSpacing.sm),
      child: Row(
        children: [
          IconButton(
            onPressed: onClose,
            icon: const Icon(Icons.close, color: ZukaColors.ink5),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: ZukaSpacing.sm, vertical: ZukaSpacing.xs),
            decoration: BoxDecoration(
              color: ZukaColors.ink0.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text('$ticketCount on the list',
                style: ZukaTypography.micro.copyWith(color: ZukaColors.ink5)),
          ),
          const Spacer(),
          ValueListenableBuilder<MobileScannerState>(
            valueListenable: camera,
            builder: (context, state, _) {
              final on = state.torchState == TorchState.on;
              return IconButton(
                onPressed: () => camera.toggleTorch(),
                icon: Icon(on ? Icons.flash_on : Icons.flash_off,
                    color: on ? ZukaColors.emberGold : ZukaColors.ink5),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// A thin scrim while a check-in is in flight — a single quiet indicator (the
/// verdict card lands next; no scan-while-showing).
class _CheckingScrim extends StatelessWidget {
  const _CheckingScrim();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0x66000000),
      child: Center(
        child: CircularProgressIndicator(color: ZukaColors.ink5),
      ),
    );
  }
}

/// Shown when the camera can't run (permission denied / unavailable). Never a
/// dead end — the operator is pointed at the by-hand path (a typed-ref check
/// arrives with the backend follow-up; for now, call the organiser).
class _CameraUnavailable extends StatelessWidget {
  const _CameraUnavailable({required this.error});
  final MobileScannerException error;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: ZukaColors.midnight,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(ZukaSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.no_photography_outlined,
                  size: 40, color: ZukaColors.ink3),
              const SizedBox(height: ZukaSpacing.md),
              Text(
                'The camera can’t start.\nAllow camera access to scan tickets.',
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The full-bleed verdict card (§10.6 · A-07 operator-screen exception). One
/// verdict word at display size, the honest sub-line, and a tap-anywhere to scan
/// the next ticket. Public + camera-free so the five states are widget-testable.
class ScanVerdictCard extends StatelessWidget {
  const ScanVerdictCard({
    super.key,
    required this.verdict,
    required this.onNext,
    this.checkedInAt,
  });

  final ScanVerdict verdict;
  final DateTime? checkedInAt;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final v = _visual(verdict, checkedInAt);
    return Positioned.fill(
      child: GestureDetector(
        onTap: onNext,
        behavior: HitTestBehavior.opaque,
        child: ColoredBox(
          color: v.bg,
          child: Padding(
            padding: const EdgeInsets.all(ZukaSpacing.xl),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(v.icon, color: v.fg, size: 56),
                const SizedBox(height: ZukaSpacing.md),
                Text(
                  v.word,
                  textAlign: TextAlign.center,
                  style: ZukaTypography.display.copyWith(color: v.fg),
                ),
                const SizedBox(height: ZukaSpacing.sm),
                // §10.6 sunlight-legibility fix: `body` at ink5/warning-midnight
                // sits near 3:1 on these full-bleed state colours — below AA for
                // 16px text on the screen most likely read outdoors in glare.
                // Size/weight only (h3 = 18/w600) — the colour law stays exactly
                // as ruled; no new tint or shadow.
                Text(
                  v.line,
                  textAlign: TextAlign.center,
                  style: ZukaTypography.h3.copyWith(color: v.fg),
                ),
                const SizedBox(height: ZukaSpacing.xl),
                Text(
                  'Tap to scan the next ticket',
                  style: ZukaTypography.caption
                      .copyWith(color: v.fg, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static ({Color bg, Color fg, IconData icon, String word, String line}) _visual(
    ScanVerdict verdict,
    DateTime? checkedInAt,
  ) {
    switch (verdict) {
      case ScanVerdict.valid:
        final t = checkedInAt?.toLocal();
        final line = t == null
            ? 'Checked in.'
            : 'Checked in at ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}.';
        return (
          bg: ZukaColors.success,
          fg: ZukaColors.ink5,
          icon: Icons.check_circle,
          word: 'GO AHEAD',
          line: line,
        );
      case ScanVerdict.alreadyIn:
        return (
          bg: ZukaColors.warning,
          fg: ZukaColors.midnight,
          icon: Icons.info,
          word: 'ALREADY IN',
          line: "If that wasn't them, call the organiser.",
        );
      case ScanVerdict.notInList:
        return (
          bg: ZukaColors.error,
          fg: ZukaColors.ink5,
          icon: Icons.cancel,
          word: 'NOT ON THIS LIST',
          line:
              'Their ticket may be newer than the list — ask them to open it fresh.',
        );
      case ScanVerdict.stale:
        return (
          bg: ZukaColors.warning,
          fg: ZukaColors.midnight,
          icon: Icons.history,
          word: 'STALE TICKET',
          line: "This ticket isn't valid any more — expired or cancelled.",
        );
      case ScanVerdict.unreachable:
        return (
          bg: ZukaColors.info,
          fg: ZukaColors.ink5,
          icon: Icons.wifi_off,
          word: "COULDN'T CHECK",
          line: 'No signal reached the gate — try again.',
        );
    }
  }
}
