// F027 Phase 1 — the scanner session lifecycle: the organiser set-up controller
// and the operator entry controller over every documented outcome, the
// commit-once invariant (mutation-teeth), and the pure link/PIN helpers. No
// Supabase, no network.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/scanner/scanner_links.dart';
import 'package:zuka/features/scanner/scanner_models.dart';
import 'package:zuka/features/scanner/scanner_providers.dart';
import 'package:zuka/features/scanner/scanner_repository.dart';

final _dummy = SupabaseClient('http://localhost', 'k');

GateManifest _manifest({int tickets = 214}) => GateManifest(
      manifestId: 'man-1',
      gatheringId: 'g-1',
      ticketCount: tickets,
      admittedCount: 0,
      generatedAt: DateTime(2026, 7, 20, 18),
      validUntil: DateTime(2026, 7, 21, 18),
    );

/// Fakes the four Phase-1 RPCs. Counts calls (commit-once teeth), records the
/// args passed, and can return a chosen result or throw a mapped exception.
class FakeScannerRepo extends ScannerRepository {
  FakeScannerRepo() : super(ZukaRpcClient(_dummy));

  int createCalls = 0, generateCalls = 0, downloadCalls = 0, deactivateCalls = 0;
  String? lastGathering, lastCreatePin, lastDownloadSession, lastDownloadPin;
  String? lastDeactivateSession;

  String newSessionId = 'sess-uuid-1';
  ZukaRpcException? createError, generateError, downloadError, deactivateError;

  /// The download result. `null` models the empty (neutral mismatch) response.
  GateManifest? downloadResult = _manifest();
  bool deactivateResult = true;

  @override
  Future<String> createScannerSession({
    required String gatheringId,
    required String pin,
  }) async {
    createCalls++;
    lastGathering = gatheringId;
    lastCreatePin = pin;
    if (createError != null) throw createError!;
    return newSessionId;
  }

  @override
  Future<String> generateManifest({
    required String gatheringId,
    required String sessionId,
  }) async {
    generateCalls++;
    if (generateError != null) throw generateError!;
    return 'man-uuid-1';
  }

  @override
  Future<GateManifest?> downloadManifest({
    required String sessionId,
    required String operatorPin,
  }) async {
    downloadCalls++;
    lastDownloadSession = sessionId;
    lastDownloadPin = operatorPin;
    if (downloadError != null) throw downloadError!;
    return downloadResult;
  }

  @override
  Future<bool> deactivateSession({required String sessionId}) async {
    deactivateCalls++;
    lastDeactivateSession = sessionId;
    if (deactivateError != null) throw deactivateError!;
    return deactivateResult;
  }
}

/// A repo whose create/download never completes — lets a test observe the
/// synchronous commit-once guard before the future settles.
class HangingScannerRepo extends ScannerRepository {
  HangingScannerRepo() : super(ZukaRpcClient(_dummy));
  int createCalls = 0, downloadCalls = 0;

  @override
  Future<String> createScannerSession({
    required String gatheringId,
    required String pin,
  }) {
    createCalls++;
    return Completer<String>().future;
  }

  @override
  Future<GateManifest?> downloadManifest({
    required String sessionId,
    required String operatorPin,
  }) {
    downloadCalls++;
    return Completer<GateManifest?>().future;
  }
}

ProviderContainer _setupContainer(ScannerRepository repo, String gid) {
  final c = ProviderContainer(
    overrides: [scannerRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(c.dispose);
  final sub = c.listen(gateSetupControllerProvider(gid), (_, _) {});
  addTearDown(sub.close);
  return c;
}

ProviderContainer _entryContainer(ScannerRepository repo) {
  final c = ProviderContainer(
    overrides: [scannerRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(c.dispose);
  final sub = c.listen(gateEntryControllerProvider, (_, _) {});
  addTearDown(sub.close);
  return c;
}

void main() {
  group('generateGatePin', () {
    test('always exactly 6 digits (the create_scanner_session contract)', () {
      final re = RegExp(r'^[0-9]{6}$');
      for (var i = 0; i < 200; i++) {
        expect(re.hasMatch(generateGatePin()), isTrue);
      }
    });

    test('is not a constant (entropy sanity)', () {
      final pins = {for (var i = 0; i < 50; i++) generateGatePin()};
      expect(pins.length, greaterThan(1));
    });
  });

  group('gate link helpers', () {
    test('buildGateLink embeds the session id under the s param', () {
      expect(buildGateLink('sess-uuid-1'), 'zuka://scan?s=sess-uuid-1');
      expect(kGateSessionParam, 's');
    });

    test('gateReference is a display-only XXXX-XXXX of the id head', () {
      expect(gateReference('0123abcd-4567-89ef-0000-000000000000'), '0123-ABCD');
    });
  });

  group('GateSetupController.setUpGate', () {
    const gid = 'g-1';

    test('success → ready with a session, a 6-digit PIN, and the ticket count',
        () async {
      final repo = FakeScannerRepo();
      final c = _setupContainer(repo, gid);

      await c
          .read(gateSetupControllerProvider(gid).notifier)
          .setUpGate(title: 'Afrobeat Fridays');

      final s = c.read(gateSetupControllerProvider(gid));
      expect(s.phase, GateSetupPhase.ready);
      expect(s.session!.sessionId, 'sess-uuid-1');
      expect(s.session!.gatheringTitle, 'Afrobeat Fridays');
      expect(RegExp(r'^[0-9]{6}$').hasMatch(s.session!.pin), isTrue);
      expect(s.session!.ticketCount, 214);
      // create → generate → confirming download, each once, with the right args.
      expect(repo.createCalls, 1);
      expect(repo.generateCalls, 1);
      expect(repo.downloadCalls, 1);
      expect(repo.lastGathering, gid);
      expect(repo.lastCreatePin, s.session!.pin);
      expect(repo.lastDownloadPin, s.session!.pin);
    });

    test('a manifest/confirm hiccup after create still hands off a live gate',
        () async {
      final repo = FakeScannerRepo()
        ..generateError = const ZukaRpcException(
            userMessage: 'x', isNetwork: true); // generate blows up
      final c = _setupContainer(repo, gid);

      await c
          .read(gateSetupControllerProvider(gid).notifier)
          .setUpGate(title: 'Night');

      final s = c.read(gateSetupControllerProvider(gid));
      expect(s.phase, GateSetupPhase.ready,
          reason: 'the session already exists — never fail the whole set-up');
      expect(s.session!.ticketCount, isNull, reason: 'no count without a confirm');
      expect(repo.createCalls, 1);
    });

    test('a create failure → error phase with the mapped copy', () async {
      final repo = FakeScannerRepo()
        ..createError = const ZukaRpcException(
            userMessage: "That's not something you can do right now.",
            rawCode: '23514');
      final c = _setupContainer(repo, gid);

      await c
          .read(gateSetupControllerProvider(gid).notifier)
          .setUpGate(title: 'Night');

      final s = c.read(gateSetupControllerProvider(gid));
      expect(s.phase, GateSetupPhase.error);
      expect(s.error, "That's not something you can do right now.");
    });

    test('a network create failure → calm offline copy + flag', () async {
      final repo = FakeScannerRepo()
        ..createError =
            const ZukaRpcException(userMessage: 'x', isNetwork: true);
      final c = _setupContainer(repo, gid);

      await c
          .read(gateSetupControllerProvider(gid).notifier)
          .setUpGate(title: 'Night');

      final s = c.read(gateSetupControllerProvider(gid));
      expect(s.phase, GateSetupPhase.error);
      expect(s.errorIsNetwork, isTrue);
      expect(s.error, contains("Can't reach Kampala"));
    });

    // MUTATION-TOOTH — two overlapping set-ups create the session EXACTLY once.
    // Remove the `isBusy || ready` guard and createCalls becomes 2 → red.
    test('two overlapping set-ups create the session once', () async {
      final repo = HangingScannerRepo();
      final c = _setupContainer(repo, gid);
      final ctrl = c.read(gateSetupControllerProvider(gid).notifier);

      // ignore: unawaited_futures
      ctrl.setUpGate(title: 'Night');
      // ignore: unawaited_futures
      ctrl.setUpGate(title: 'Night');
      await Future<void>.delayed(Duration.zero);

      expect(repo.createCalls, 1);
      expect(c.read(gateSetupControllerProvider(gid)).phase,
          GateSetupPhase.creating);
    });

    test('closeGate (RF070) deactivates the session server-side', () async {
      final repo = FakeScannerRepo();
      final c = _setupContainer(repo, gid);
      final ctrl = c.read(gateSetupControllerProvider(gid).notifier);
      await ctrl.setUpGate(title: 'Night');

      final ok = await ctrl.closeGate();
      expect(ok, isTrue);
      expect(repo.deactivateCalls, 1);
      expect(repo.lastDeactivateSession, 'sess-uuid-1');
    });

    test('closeGate returns false (keeps the hand-off) on a network failure',
        () async {
      final repo = FakeScannerRepo()
        ..deactivateError =
            const ZukaRpcException(userMessage: 'x', isNetwork: true);
      final c = _setupContainer(repo, gid);
      final ctrl = c.read(gateSetupControllerProvider(gid).notifier);
      await ctrl.setUpGate(title: 'Night');

      expect(await ctrl.closeGate(), isFalse);
    });
  });

  group('GateEntryController.openGate — the S013 honest outcomes', () {
    test('a manifest → open, with its summary, calling download once', () async {
      final repo = FakeScannerRepo()..downloadResult = _manifest(tickets: 42);
      final c = _entryContainer(repo);

      await c
          .read(gateEntryControllerProvider.notifier)
          .openGate(sessionId: 'sess-9', pin: '123456');

      final s = c.read(gateEntryControllerProvider);
      expect(s.phase, GateEntryPhase.open);
      expect(s.manifest!.ticketCount, 42);
      expect(repo.downloadCalls, 1);
      expect(repo.lastDownloadSession, 'sess-9');
      expect(repo.lastDownloadPin, '123456');
    });

    test('an EMPTY result → mismatch (neutral — wrong/unknown/expired, one line)',
        () async {
      final repo = FakeScannerRepo()..downloadResult = null;
      final c = _entryContainer(repo);

      await c
          .read(gateEntryControllerProvider.notifier)
          .openGate(sessionId: 'sess-9', pin: '000000');

      expect(c.read(gateEntryControllerProvider).phase, GateEntryPhase.mismatch);
    });

    test('ZK423 → lockout (the self-healing pause)', () async {
      final repo = FakeScannerRepo()
        ..downloadError =
            const ZukaRpcException(userMessage: 'x', rawCode: 'ZK423');
      final c = _entryContainer(repo);

      await c
          .read(gateEntryControllerProvider.notifier)
          .openGate(sessionId: 'sess-9', pin: '000000');

      expect(c.read(gateEntryControllerProvider).phase, GateEntryPhase.lockout);
    });

    test('a network failure → offline', () async {
      final repo = FakeScannerRepo()
        ..downloadError =
            const ZukaRpcException(userMessage: 'x', isNetwork: true);
      final c = _entryContainer(repo);

      await c
          .read(gateEntryControllerProvider.notifier)
          .openGate(sessionId: 'sess-9', pin: '000000');

      expect(c.read(gateEntryControllerProvider).phase, GateEntryPhase.offline);
    });

    test('an UNEXPECTED mapped error → the neutral mismatch line (never leaks)',
        () async {
      final repo = FakeScannerRepo()
        ..downloadError =
            const ZukaRpcException(userMessage: 'boom', rawCode: '42501');
      final c = _entryContainer(repo);

      await c
          .read(gateEntryControllerProvider.notifier)
          .openGate(sessionId: 'sess-9', pin: '000000');

      expect(c.read(gateEntryControllerProvider).phase, GateEntryPhase.mismatch);
    });

    // MUTATION-TOOTH — two overlapping opens call download EXACTLY once.
    test('two overlapping opens download once', () async {
      final repo = HangingScannerRepo();
      final c = _entryContainer(repo);
      final ctrl = c.read(gateEntryControllerProvider.notifier);

      // ignore: unawaited_futures
      ctrl.openGate(sessionId: 'sess-9', pin: '123456');
      // ignore: unawaited_futures
      ctrl.openGate(sessionId: 'sess-9', pin: '123456');
      await Future<void>.delayed(Duration.zero);

      expect(repo.downloadCalls, 1);
      expect(c.read(gateEntryControllerProvider).phase, GateEntryPhase.opening);
    });

    test('after a mismatch the operator can retry, and it fires again', () async {
      final repo = FakeScannerRepo()..downloadResult = null; // mismatch
      final c = _entryContainer(repo);
      final ctrl = c.read(gateEntryControllerProvider.notifier);

      await ctrl.openGate(sessionId: 'sess-9', pin: '000000');
      expect(c.read(gateEntryControllerProvider).phase, GateEntryPhase.mismatch);

      repo.downloadResult = _manifest(); // correct PIN this time
      await ctrl.openGate(sessionId: 'sess-9', pin: '123456');

      expect(repo.downloadCalls, 2);
      expect(c.read(gateEntryControllerProvider).phase, GateEntryPhase.open);
    });
  });
}
