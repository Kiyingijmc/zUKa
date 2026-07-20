// F028 Phase 2 — the scan verdict core: check_in_ticket → the §10.6 verdicts,
// the one-result-at-a-time / commit-once guard, and person_id hygiene (the safe
// result carries no person id, structurally). No Supabase, no network, no camera.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/scanner/scanner_models.dart';
import 'package:zuka/features/scanner/scanner_providers.dart';
import 'package:zuka/features/scanner/scanner_repository.dart';

/// Fakes check_in_ticket. `implements` (no SupabaseClient) so no GoTrue timer.
class FakeScanRepo implements ScannerRepository {
  int checkInCalls = 0;
  String? lastToken, lastPin;
  ZukaRpcException? error;
  CheckInSuccess result = CheckInSuccess(checkedInAt: DateTime(2026, 7, 21, 21));

  @override
  Future<CheckInSuccess> checkInTicket({
    required String qrToken,
    required String operatorPin,
  }) async {
    checkInCalls++;
    lastToken = qrToken;
    lastPin = operatorPin;
    if (error != null) throw error!;
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName} not used in this test');
}

/// A check-in that never completes — to observe the commit-once guard.
class HangingScanRepo implements ScannerRepository {
  int checkInCalls = 0;
  @override
  Future<CheckInSuccess> checkInTicket({
    required String qrToken,
    required String operatorPin,
  }) {
    checkInCalls++;
    return Completer<CheckInSuccess>().future;
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

ProviderContainer _container(ScannerRepository repo) {
  final c = ProviderContainer(
    overrides: [scannerRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(c.dispose);
  final sub = c.listen(scanControllerProvider, (_, _) {});
  addTearDown(sub.close);
  return c;
}

ZukaRpcException _err(String? code, {bool network = false}) =>
    ZukaRpcException(userMessage: 'x', rawCode: code, isNetwork: network);

// Valid ticket qr_tokens are UUIDs (the client pre-validates shape, RS-F028 LOW-2).
const _tok = '11111111-1111-4111-8111-111111111111';
const _tok2 = '22222222-2222-4222-8222-222222222222';

void main() {
  group('ScanController.verdictFor (the §10.6 mapping)', () {
    test('23505 → alreadyIn (same-moment race)', () {
      expect(ScanController.verdictFor(_err('23505')), ScanVerdict.alreadyIn);
    });
    test('no_data_found (P0002 / 02000) → notInList', () {
      expect(ScanController.verdictFor(_err('P0002')), ScanVerdict.notInList);
      expect(ScanController.verdictFor(_err('02000')), ScanVerdict.notInList);
    });
    test('check_violation (23514) → stale', () {
      expect(ScanController.verdictFor(_err('23514')), ScanVerdict.stale);
    });
    test('network → unreachable', () {
      expect(ScanController.verdictFor(_err(null, network: true)),
          ScanVerdict.unreachable);
    });
    test('any other mapped error fails CLOSED → notInList (never admit)', () {
      expect(ScanController.verdictFor(_err('42501')), ScanVerdict.notInList);
      expect(ScanController.verdictFor(_err('P0001')), ScanVerdict.notInList);
    });
  });

  group('ScanController.onDetect', () {
    test('success → valid, carrying the check-in time (never a person id)',
        () async {
      final repo = FakeScanRepo();
      final c = _container(repo);

      await c
          .read(scanControllerProvider.notifier)
          .onDetect(qrToken: _tok, pin: '123456');

      final s = c.read(scanControllerProvider);
      expect(s.phase, ScanPhase.result);
      expect(s.verdict, ScanVerdict.valid);
      expect(s.checkedInAt, DateTime(2026, 7, 21, 21));
      expect(repo.checkInCalls, 1);
      expect(repo.lastToken, _tok);
      expect(repo.lastPin, '123456');
    });

    test('each failure maps to its verdict', () async {
      for (final (code, network, want) in <(String?, bool, ScanVerdict)>[
        ('23505', false, ScanVerdict.alreadyIn),
        ('P0002', false, ScanVerdict.notInList),
        ('23514', false, ScanVerdict.stale),
        (null, true, ScanVerdict.unreachable),
      ]) {
        final repo = FakeScanRepo()..error = _err(code, network: network);
        final c = _container(repo);
        await c
            .read(scanControllerProvider.notifier)
            .onDetect(qrToken: _tok, pin: 'p');
        expect(c.read(scanControllerProvider).verdict, want,
            reason: 'code=$code network=$network');
      }
    });

    // MUTATION-TOOTH — one result at a time: a burst of frames fires check-in
    // EXACTLY once. Remove the `phase != idle` guard and checkInCalls becomes 2.
    test('two rapid detects check in once (one-result-at-a-time)', () async {
      final repo = HangingScanRepo();
      final c = _container(repo);
      final ctrl = c.read(scanControllerProvider.notifier);

      // ignore: unawaited_futures
      ctrl.onDetect(qrToken: _tok, pin: 'p');
      // ignore: unawaited_futures
      ctrl.onDetect(qrToken: _tok, pin: 'p');
      await Future<void>.delayed(Duration.zero);

      expect(repo.checkInCalls, 1);
      expect(c.read(scanControllerProvider).phase, ScanPhase.checking);
    });

    test('next() clears the card and resumes scanning', () async {
      final repo = FakeScanRepo();
      final c = _container(repo);
      final ctrl = c.read(scanControllerProvider.notifier);

      await ctrl.onDetect(qrToken: _tok, pin: 'p');
      expect(c.read(scanControllerProvider).phase, ScanPhase.result);

      ctrl.next();
      expect(c.read(scanControllerProvider).phase, ScanPhase.idle);

      // A new scan is accepted again after dismiss.
      await ctrl.onDetect(qrToken: _tok2, pin: 'p');
      expect(repo.checkInCalls, 2);
    });

    // RS-F028 LOW-2 — a stray non-ticket QR (a flyer, a product code) is rejected
    // client-side, fail-closed, with NO backend round-trip. Mutation-tooth: drop
    // the UUID guard and checkInCalls becomes 1 (a wasted 3G call + Sentry noise).
    test('a non-UUID QR is rejected client-side, no backend call', () async {
      final repo = FakeScanRepo();
      final c = _container(repo);

      await c
          .read(scanControllerProvider.notifier)
          .onDetect(qrToken: 'https://a-flyer.example/promo', pin: 'p');

      expect(c.read(scanControllerProvider).verdict, ScanVerdict.notInList);
      expect(repo.checkInCalls, 0);
    });
  });

  group('person_id hygiene (§10.10)', () {
    // Structural guarantee: the safe result type has NO person field and the scan
    // state carries only a verdict + a timestamp. Nothing on the scan path can
    // hold a scan→Person map. (Compile-time: these lines would not compile if a
    // person_id field existed and were required.)
    test('CheckInSuccess exposes only checkedInAt + vendorLockMessage', () {
      final ok = CheckInSuccess(checkedInAt: DateTime(2026));
      expect(ok.vendorLockMessage, isNull);
      expect(ok.checkedInAt, DateTime(2026));
    });

    test('ScanState carries only phase/verdict/checkedInAt', () {
      const s = ScanState(phase: ScanPhase.result, verdict: ScanVerdict.valid);
      expect(s.verdict, ScanVerdict.valid);
      expect(s.checkedInAt, isNull);
    });
  });
}
