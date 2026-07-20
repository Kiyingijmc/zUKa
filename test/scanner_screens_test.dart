// F027 Phase 1 — the scanner screens: FLAG_SECURE is set on both security
// surfaces (§10.3), the operator entry + organiser hand-off render, and the
// MyGathering.canSetUpGate gate. No Supabase, no network.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/organiser/models.dart';
import 'package:zuka/features/scanner/gate_handoff_screen.dart';
import 'package:zuka/features/scanner/scan_entry_screen.dart';
import 'package:zuka/features/scanner/scanner_models.dart';
import 'package:zuka/features/scanner/scanner_providers.dart';
import 'package:zuka/features/scanner/scanner_repository.dart';

const _channel = MethodChannel('africa.zuka.zuka/secure_window');

/// Records every call to the FLAG_SECURE channel; returns null (success).
List<MethodCall> _mockSecureWindow() {
  final calls = <MethodCall>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
    calls.add(call);
    return null;
  });
  addTearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, null));
  return calls;
}

bool _wasSecured(List<MethodCall> calls) => calls.any((c) =>
    c.method == 'setSecure' && (c.arguments as Map)['secure'] == true);

/// A fast fake for the hand-off (returns immediately so the screen reaches
/// ready). `implements` (not `extends`) so no real `SupabaseClient` is built —
/// constructing one starts a GoTrue/Realtime timer that trips the widget-test
/// pending-timer invariant.
class _FakeRepo implements ScannerRepository {
  @override
  Future<String> createScannerSession(
          {required String gatheringId, required String pin}) async =>
      'sess-1';
  @override
  Future<String> generateManifest(
          {required String gatheringId, required String sessionId}) async =>
      'man-1';
  @override
  Future<GateManifest?> downloadManifest(
          {required String sessionId, required String operatorPin}) async =>
      GateManifest(
        manifestId: 'man-1',
        gatheringId: 'g-1',
        ticketCount: 214,
        admittedCount: 0,
        generatedAt: DateTime(2026, 7, 20, 18),
        validUntil: DateTime(2026, 7, 21, 18),
      );
  @override
  Future<bool> deactivateSession({required String sessionId}) async => true;
  @override
  Future<CheckInSuccess> checkInTicket(
          {required String qrToken, required String operatorPin}) async =>
      throw UnimplementedError(); // not exercised by the hand-off/entry tests.
}

MyGathering _gathering({String status = 'LIVE', int tierCount = 2}) =>
    MyGathering(
      id: 'g-1',
      title: 'Afrobeat Fridays',
      status: status,
      startsAt: DateTime(2026, 7, 20, 20),
      endsAt: DateTime(2026, 7, 21, 2),
      venueName: 'The Lawns',
      tierCount: tierCount,
    );

void main() {
  group('FLAG_SECURE (§10.3 — both security surfaces)', () {
    testWidgets('operator entry blocks screenshots on mount', (tester) async {
      final calls = _mockSecureWindow();

      await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(home: ScanEntryScreen(sessionId: null)),
      ));
      await tester.pump();

      expect(_wasSecured(calls), isTrue);
    });

    testWidgets('organiser hand-off blocks screenshots on mount', (tester) async {
      final calls = _mockSecureWindow();

      await tester.pumpWidget(ProviderScope(
        overrides: [scannerRepositoryProvider.overrideWithValue(_FakeRepo())],
        child: MaterialApp(home: GateHandoffScreen(gathering: _gathering())),
      ));
      // Settle past the interim spinner to the ready card, so the async set-up
      // has resolved before teardown (an in-flight set-up leaves a pending timer).
      for (var i = 0;
          i < 12 && find.text('Your gate is ready.').evaluate().isEmpty;
          i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }

      expect(_wasSecured(calls), isTrue);
    });
  });

  group('render', () {
    testWidgets('operator entry (with a link) shows the PIN form', (tester) async {
      _mockSecureWindow();

      await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(home: ScanEntryScreen(sessionId: 'sess-1')),
      ));
      await tester.pump();

      expect(find.text('Open the gate'), findsOneWidget);
      expect(find.text('Enter the PIN'), findsOneWidget);
    });

    testWidgets('operator entry (no link) asks for the gate link', (tester) async {
      _mockSecureWindow();

      await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(home: ScanEntryScreen(sessionId: null)),
      ));
      await tester.pump();

      expect(find.textContaining('gate link'), findsWidgets);
      expect(find.text('Open the gate'), findsNothing);
    });

    testWidgets('hand-off reaches the ready card with code + PIN + close',
        (tester) async {
      _mockSecureWindow();

      await tester.pumpWidget(ProviderScope(
        overrides: [scannerRepositoryProvider.overrideWithValue(_FakeRepo())],
        child: MaterialApp(home: GateHandoffScreen(gathering: _gathering())),
      ));
      // Let the post-frame set-up + immediate fake RPCs settle (avoid
      // pumpAndSettle — the interim spinner never settles).
      for (var i = 0;
          i < 12 && find.text('Your gate is ready.').evaluate().isEmpty;
          i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }

      expect(find.text('Your gate is ready.'), findsOneWidget);
      expect(find.text('Copy gate link'), findsOneWidget);
      expect(find.text('••••••'), findsOneWidget); // PIN hidden until held
      expect(find.text('Close this gate'), findsOneWidget);
      expect(tester.takeException(), isNull); // no overflow/render error
    });
  });

  group('MyGathering.canSetUpGate', () {
    test('LIVE with tiers → yes', () {
      expect(_gathering(status: 'LIVE', tierCount: 2).canSetUpGate, isTrue);
    });
    test('upcoming (PUBLISHED/ACTIVE) with tiers → yes', () {
      expect(_gathering(status: 'PUBLISHED').canSetUpGate, isTrue);
      expect(_gathering(status: 'ACTIVE').canSetUpGate, isTrue);
    });
    test('no tiers → no (nothing to scan)', () {
      expect(_gathering(status: 'LIVE', tierCount: 0).canSetUpGate, isFalse);
    });
    test('DRAFT → no', () {
      expect(_gathering(status: 'DRAFT').canSetUpGate, isFalse);
    });
    test('terminal (ENDED/CLOSED/CANCELLED) → no', () {
      expect(_gathering(status: 'ENDED').canSetUpGate, isFalse);
      expect(_gathering(status: 'CANCELLED').canSetUpGate, isFalse);
    });
  });
}
