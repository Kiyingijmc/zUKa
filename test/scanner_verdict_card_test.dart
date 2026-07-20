// F028 Phase 2 — the full-bleed verdict card renders the five §10.6 states and
// dismisses on tap. Camera-free (ScanVerdictCard is a plain widget), so it runs
// headless; the camera surface itself is verified at the device gate.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/scanner/scan_screen.dart';
import 'package:zuka/features/scanner/scanner_models.dart';

Future<void> _pump(
  WidgetTester tester,
  ScanVerdict verdict, {
  DateTime? checkedInAt,
  VoidCallback? onNext,
}) =>
    tester.pumpWidget(MaterialApp(
      home: Stack(
        children: [
          ScanVerdictCard(
            verdict: verdict,
            checkedInAt: checkedInAt,
            onNext: onNext ?? () {},
          ),
        ],
      ),
    ));

void main() {
  testWidgets('valid shows GO AHEAD + the check-in time', (tester) async {
    await _pump(tester, ScanVerdict.valid,
        checkedInAt: DateTime(2026, 7, 21, 21, 5));
    expect(find.text('GO AHEAD'), findsOneWidget);
    expect(find.textContaining('21:05'), findsOneWidget);
  });

  testWidgets('each other verdict shows its display word', (tester) async {
    for (final (verdict, word) in <(ScanVerdict, String)>[
      (ScanVerdict.alreadyIn, 'ALREADY IN'),
      (ScanVerdict.notInList, 'NOT ON THIS LIST'),
      (ScanVerdict.stale, 'STALE TICKET'),
      (ScanVerdict.unreachable, "COULDN'T CHECK"),
    ]) {
      await _pump(tester, verdict);
      expect(find.text(word), findsOneWidget, reason: '$verdict');
      // Never accuses / never coral: the reject line stays honest.
      expect(find.textContaining('fake'), findsNothing);
    }
  });

  testWidgets('tap anywhere dismisses (onNext fires once)', (tester) async {
    var taps = 0;
    await _pump(tester, ScanVerdict.notInList, onNext: () => taps++);
    await tester.tap(find.text('NOT ON THIS LIST'));
    expect(taps, 1);
  });
}
