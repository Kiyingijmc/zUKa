// F009 — the vendor console: register controller, live-status toggle controller,
// their pure error-classification helpers, and the screen's render/empty/
// no-presence states through the REAL router. Exercises every documented hard-fail
// CODE the three vendor RPCs hand back, the commit-once invariants (mutation-teeth),
// and the availableCommands mapping. No Supabase, no network.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/router.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/vendor/vendor_console_screen.dart';
import 'package:zuka/features/vendor/vendor_models.dart';
import 'package:zuka/features/vendor/vendor_providers.dart';
import 'package:zuka/features/vendor/vendor_repository.dart';

const _gid = 'ZKA_GATH_1';
final _dummy = SupabaseClient('http://localhost', 'k');

OpenVendorTier _tier({
  String id = 't-food',
  String name = 'Food stall',
  int price = 150000,
  int? slots = 3,
}) =>
    OpenVendorTier(
      tierId: id,
      tierName: name,
      vendorCategoryId: 'cat-1',
      priceUgx: price,
      capacity: slots == null ? null : slots + 1,
      ticketsSold: 1,
      slotsRemaining: slots,
    );

/// Fakes the three real RPCs. Counts calls (commit-once teeth) and can throw a
/// chosen mapped [ZukaRpcException] per surface to model each failure code.
class FakeVendorRepo extends VendorRepository {
  FakeVendorRepo() : super(ZukaRpcClient(_dummy));

  List<OpenVendorTier> tiers = const [];

  int registerCalls = 0;
  String? lastRegisterTier;
  ZukaRpcException? registerError;
  RegisteredCredential registerResult = const RegisteredCredential(
    ticketId: 'tk-1',
    ticketRef: 'ZKA-VND-0007',
    amountUgx: 150000,
    txRef: 'tx-1',
    vendorTeamId: 'team-1',
  );

  int toggleCalls = 0;
  VendorStatusCommand? lastCommand;
  ZukaRpcException? toggleError;
  VendorStatusResult toggleResult = const VendorStatusResult(
    vendorPresenceId: 'vp-1',
    oldStatus: 'LIVE',
    newStatus: 'PAUSED',
  );

  int contextCalls = 0;
  VendorConsoleContext? consoleContext;

  @override
  Future<VendorConsoleContext?> resolveConsoleContext(String gatheringId) async {
    contextCalls++;
    return consoleContext;
  }

  @override
  Future<List<OpenVendorTier>> listOpenTiers(String gatheringId) async => tiers;

  @override
  Future<RegisteredCredential> registerCredential({
    required String gatheringId,
    required String tierId,
    required String vendorTeamId,
    required String termsTemplateId,
  }) async {
    registerCalls++;
    lastRegisterTier = tierId;
    if (registerError != null) throw registerError!;
    return registerResult;
  }

  @override
  Future<VendorStatusResult> toggleStatus({
    required String vendorPresenceId,
    required VendorStatusCommand command,
  }) async {
    toggleCalls++;
    lastCommand = command;
    if (toggleError != null) throw toggleError!;
    return toggleResult;
  }
}

/// A repo whose register/toggle never completes — lets a test observe the
/// synchronous in-flight guard before the future settles.
class HangingVendorRepo extends VendorRepository {
  HangingVendorRepo() : super(ZukaRpcClient(_dummy));
  int registerCalls = 0;
  int toggleCalls = 0;
  @override
  Future<RegisteredCredential> registerCredential({
    required String gatheringId,
    required String tierId,
    required String vendorTeamId,
    required String termsTemplateId,
  }) {
    registerCalls++;
    return Completer<RegisteredCredential>().future;
  }

  @override
  Future<VendorStatusResult> toggleStatus({
    required String vendorPresenceId,
    required VendorStatusCommand command,
  }) {
    toggleCalls++;
    return Completer<VendorStatusResult>().future;
  }
}

ProviderContainer _container(VendorRepository repo) {
  final c = ProviderContainer(
    overrides: [vendorRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(c.dispose);
  return c;
}

// --- register controller helpers ---
VendorRegisterController _reg(ProviderContainer c) {
  final sub = c.listen(vendorRegisterControllerProvider(_gid), (_, _) {});
  addTearDown(sub.close);
  return c.read(vendorRegisterControllerProvider(_gid).notifier);
}

VendorRegisterState _regState(ProviderContainer c) =>
    c.read(vendorRegisterControllerProvider(_gid));

Future<void> _doRegister(VendorRegisterController ctrl) => ctrl.register(
      tierId: 't-food',
      vendorTeamId: 'team-1',
      termsTemplateId: 'terms-1',
    );

// --- toggle controller helpers ---
// N3 (RF009): the controller is keyed by the presence id ALONE — no status in the
// key — so a context refetch that changes only the status never re-keys and discards
// an in-flight/just-advanced toggle. `build` therefore seeds a NULL status; the
// controller learns the truth from its first successful toggle result.
const _presence = 'vp-1';

VendorToggleController _tog(ProviderContainer c, [String presenceId = _presence]) {
  final sub = c.listen(vendorToggleControllerProvider(presenceId), (_, _) {});
  addTearDown(sub.close);
  return c.read(vendorToggleControllerProvider(presenceId).notifier);
}

VendorToggleState _togState(ProviderContainer c, [String presenceId = _presence]) =>
    c.read(vendorToggleControllerProvider(presenceId));

Future<void> _pump(WidgetTester t, List<Override> overrides) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp.router(
        theme: ZukaTheme.dark,
        routerConfig: buildRouter(initialLocation: '/g/$_gid/vendors'),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  group('VendorRegisterController.register outcomes', () {
    test('success → registered with the credential, calling the RPC once',
        () async {
      final repo = FakeVendorRepo();
      final c = _container(repo);

      await _doRegister(_reg(c));

      final s = _regState(c);
      expect(s.phase, RegisterPhase.registered);
      expect(s.credential?.ticketRef, 'ZKA-VND-0007');
      expect(s.credential?.amountUgx, 150000);
      expect(s.isTerminalSuccess, isTrue);
      expect(repo.registerCalls, 1);
      expect(repo.lastRegisterTier, 't-food');
    });

    test('23505 is a SOFT state — alreadyRegistered, never a red error',
        () async {
      final repo = FakeVendorRepo()
        ..registerError = const ZukaRpcException(
          userMessage: 'Someone else just claimed that — try again.',
          rawCode: '23505',
        );
      final c = _container(repo);

      await _doRegister(_reg(c));

      final s = _regState(c);
      expect(s.phase, RegisterPhase.alreadyRegistered,
          reason: 'a duplicate credential lands on the confirmation, not an error');
      expect(s.isTerminalSuccess, isTrue);
      expect(s.error, isNull);
      expect(s.credential, isNull, reason: '23505 carries no fresh credential');
    });

    test('23514 → the fee/terms hard-fail copy, not a raw constraint', () async {
      final repo = FakeVendorRepo()
        ..registerError = const ZukaRpcException(
          userMessage: "That's not something you can do right now.",
          rawCode: '23514',
        );
      final c = _container(repo);

      await _doRegister(_reg(c));

      final s = _regState(c);
      expect(s.phase, RegisterPhase.error);
      expect(s.error, contains('platform fee'));
      expect(s.error, contains('terms'));
      expect(s.errorIsNetwork, isFalse);
    });

    test('network-ambiguous → distinct "check before registering again" copy',
        () async {
      final repo = FakeVendorRepo()
        ..registerError = const ZukaRpcException(
          userMessage: 'The network is slow right now — try again in a moment.',
          isNetwork: true,
        );
      final c = _container(repo);

      await _doRegister(_reg(c));

      final s = _regState(c);
      expect(s.phase, RegisterPhase.error);
      expect(s.errorIsNetwork, isTrue);
      expect(s.error, contains('check'));
      expect(repo.registerCalls, 1, reason: 'never an auto-retry loop');
    });

    // MUTATION-TOOTH — two overlapping registers fire the RPC EXACTLY once. Remove
    // the `registering || isTerminalSuccess` guard and registerCalls becomes 2.
    test('two overlapping registers call the RPC once', () async {
      final repo = HangingVendorRepo();
      final c = _container(repo);
      final ctrl = _reg(c);

      // ignore: unawaited_futures
      _doRegister(ctrl);
      // ignore: unawaited_futures
      _doRegister(ctrl);
      await Future<void>.delayed(Duration.zero);

      expect(repo.registerCalls, 1);
      expect(_regState(c).phase, RegisterPhase.registering);
    });

    // MUTATION-TOOTH — a register after success is never resent (one credential
    // per team per gathering; the client never re-fires).
    test('a register after success does not re-fire', () async {
      final repo = FakeVendorRepo();
      final c = _container(repo);

      await _doRegister(_reg(c));
      await _doRegister(_reg(c));

      expect(repo.registerCalls, 1);
      expect(_regState(c).phase, RegisterPhase.registered);
    });
  });

  group('classifyRegisterError (pure — each documented code → copy)', () {
    test('42501 → account-not-set-up copy', () {
      final o = classifyRegisterError(
          const ZukaRpcException(userMessage: 'x', rawCode: '42501'));
      expect(o.message, contains("isn't set up"));
      expect(o.alreadyRegistered, isFalse);
    });

    test('P0002 no_data_found → tier-gone copy', () {
      final o = classifyRegisterError(
          const ZukaRpcException(userMessage: 'x', rawCode: 'P0002'));
      expect(o.message, contains("isn't available"));
    });

    test('unmapped code falls back to the wrapper copy', () {
      final o = classifyRegisterError(
          const ZukaRpcException(userMessage: 'wrapper copy', rawCode: '99999'));
      expect(o.message, 'wrapper copy');
    });
  });

  group('VendorToggleController.toggle outcomes', () {
    test('OPEN happy path → local status advances, calling the RPC once',
        () async {
      final repo = FakeVendorRepo()
        ..toggleResult = const VendorStatusResult(
            vendorPresenceId: 'vp-1', oldStatus: 'PAUSED', newStatus: 'LIVE');
      final c = _container(repo);

      await _tog(c).toggle(VendorStatusCommand.open);

      final s = _togState(c);
      expect(s.currentStatus, 'LIVE');
      expect(s.phase, TogglePhase.idle);
      expect(s.inFlight, isNull);
      expect(repo.toggleCalls, 1);
      expect(repo.lastCommand, VendorStatusCommand.open);
    });

    // MUTATION-TOOTH (N3) — once a toggle advances the local status to CLOSED, the
    // presence is terminal and a further toggle no-ops (the `isClosed` guard). Post-N3
    // the controller learns CLOSED from the toggle RESULT, not a family key.
    test('a locally-advanced CLOSED presence is terminal — no further toggle',
        () async {
      final repo = FakeVendorRepo()
        ..toggleResult = const VendorStatusResult(
            vendorPresenceId: 'vp-1', oldStatus: 'LIVE', newStatus: 'CLOSED');
      final c = _container(repo);
      final ctrl = _tog(c);

      await ctrl.toggle(VendorStatusCommand.done); // → CLOSED
      expect(_togState(c).currentStatus, 'CLOSED');
      expect(repo.toggleCalls, 1);

      await ctrl.toggle(VendorStatusCommand.open); // refused client-side
      expect(repo.toggleCalls, 1, reason: 'a closed listing never re-toggles');
    });

    test('23514 (closed server-side) → the closed copy', () async {
      final repo = FakeVendorRepo()
        ..toggleError = const ZukaRpcException(
            userMessage: "That's not something you can do right now.",
            rawCode: '23514');
      final c = _container(repo);

      await _tog(c).toggle(VendorStatusCommand.pause);

      final s = _togState(c);
      expect(s.phase, TogglePhase.error);
      expect(s.error, contains('closed'));
      expect(s.inFlight, isNull);
    });

    // MUTATION-TOOTH — two overlapping toggles fire the RPC exactly once.
    test('two overlapping toggles call the RPC once', () async {
      final repo = HangingVendorRepo();
      final c = _container(repo);
      final ctrl = _tog(c);

      // ignore: unawaited_futures
      ctrl.toggle(VendorStatusCommand.pause);
      // ignore: unawaited_futures
      ctrl.toggle(VendorStatusCommand.soldOut);
      await Future<void>.delayed(Duration.zero);

      expect(repo.toggleCalls, 1);
      expect(_togState(c).phase, TogglePhase.toggling);
    });
  });

  group('availableCommands (pure mapping)', () {
    test('LIVE offers everything but Open', () {
      final cmds = availableCommands('LIVE');
      expect(cmds, isNot(contains(VendorStatusCommand.open)));
      expect(cmds, contains(VendorStatusCommand.pause));
      expect(cmds, contains(VendorStatusCommand.done));
    });

    test('PAUSED offers Open (back to live)', () {
      expect(availableCommands('PAUSED'), contains(VendorStatusCommand.open));
    });

    test('CLOSED is terminal — no commands', () {
      expect(availableCommands('CLOSED'), isEmpty);
    });

    test('no presence status yet → all four commands', () {
      expect(availableCommands(null).length, 4);
    });
  });

  group('VendorConsoleScreen (through the real router)', () {
    // Pumping at '/g/:id/vendors' and finding the console's widgets IS the proof
    // the route is registered (not the reserved stub) and resolves to the screen.
    testWidgets('renders the open tiers with names and prices', (t) async {
      final repo = FakeVendorRepo();
      await _pump(t, [
        vendorRepositoryProvider.overrideWithValue(repo),
        openVendorTiersProvider(_gid).overrideWith(
            (ref) async => [_tier(name: 'Food stall'), _tier(id: 't-bar', name: 'Bar', price: 300000, slots: null)]),
        vendorConsoleContextProvider(_gid).overrideWith((ref) async => null),
      ]);

      expect(find.text('Food stall'), findsOneWidget);
      expect(find.text('Bar'), findsOneWidget);
      expect(find.text('UGX 150,000'), findsOneWidget);
      expect(find.text('3 slots left'), findsOneWidget);
    });

    testWidgets('empty tiers → the honest empty state', (t) async {
      await _pump(t, [
        vendorRepositoryProvider.overrideWithValue(FakeVendorRepo()),
        openVendorTiersProvider(_gid).overrideWith((ref) async => const []),
        vendorConsoleContextProvider(_gid).overrideWith((ref) async => null),
      ]);

      expect(find.text('No open vendor tiers for this gathering right now.'),
          findsOneWidget);
    });

    testWidgets('no presence row → the toggle degrades to explanatory copy',
        (t) async {
      await _pump(t, [
        vendorRepositoryProvider.overrideWithValue(FakeVendorRepo()),
        openVendorTiersProvider(_gid).overrideWith((ref) async => [_tier()]),
        // Registered (team + terms) but NOT checked in → no presence id.
        vendorConsoleContextProvider(_gid).overrideWith((ref) async =>
            const VendorConsoleContext(
                vendorTeamId: 'team-1', termsTemplateId: 'terms-1')),
      ]);

      expect(find.textContaining('checked in at the gathering gate'),
          findsOneWidget);
      // No live-status command chips when there is no presence to act on.
      expect(find.text('Pause'), findsNothing);
    });

    testWidgets('a live presence → the status headline + command chips render',
        (t) async {
      await _pump(t, [
        vendorRepositoryProvider.overrideWithValue(FakeVendorRepo()),
        openVendorTiersProvider(_gid).overrideWith((ref) async => [_tier()]),
        vendorConsoleContextProvider(_gid).overrideWith((ref) async =>
            const VendorConsoleContext(
                vendorTeamId: 'team-1',
                termsTemplateId: 'terms-1',
                vendorPresenceId: 'vp-1',
                currentStatus: 'LIVE')),
      ]);

      expect(find.textContaining('Open now'), findsOneWidget);
      expect(find.text('Pause'), findsOneWidget);
      expect(find.text('Close for today'), findsOneWidget);
      // Register enabled (context resolved) — the primary label, not the seam one.
      expect(find.text('Register'), findsOneWidget);
    });

    testWidgets('null context → register is the disabled set-up-team affordance',
        (t) async {
      await _pump(t, [
        vendorRepositoryProvider.overrideWithValue(FakeVendorRepo()),
        openVendorTiersProvider(_gid).overrideWith((ref) async => [_tier()]),
        vendorConsoleContextProvider(_gid).overrideWith((ref) async => null),
      ]);

      expect(find.text('Set up your team to register'), findsOneWidget);
      expect(find.text('Register'), findsNothing);
    });

    // ---- N1: "Close for today" (DONE) is irreversible → requires a confirm ----

    Future<FakeVendorRepo> pumpLivePresence(WidgetTester t) async {
      final repo = FakeVendorRepo();
      await _pump(t, [
        vendorRepositoryProvider.overrideWithValue(repo),
        openVendorTiersProvider(_gid).overrideWith((ref) async => [_tier()]),
        vendorConsoleContextProvider(_gid).overrideWith((ref) async =>
            const VendorConsoleContext(
                vendorTeamId: 'team-1',
                termsTemplateId: 'terms-1',
                vendorPresenceId: 'vp-1',
                currentStatus: 'LIVE')),
      ]);
      return repo;
    }

    testWidgets('N1: tapping "Close for today" opens an irreversible-warning confirm',
        (t) async {
      final repo = await pumpLivePresence(t);

      // The command chip is the only "Close for today" before the dialog opens.
      await t.tap(find.text('Close for today'));
      await t.pumpAndSettle();

      expect(find.text('Close your stall for today?'), findsOneWidget);
      expect(find.textContaining("can't reopen it here"), findsOneWidget);
      // Nothing has fired yet — the confirm gates the RPC.
      expect(repo.toggleCalls, 0);
    });

    testWidgets('N1: "Keep it open" cancels — DONE never fires', (t) async {
      final repo = await pumpLivePresence(t);

      await t.tap(find.text('Close for today'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(TextButton, 'Keep it open'));
      await t.pumpAndSettle();

      expect(find.text('Close your stall for today?'), findsNothing);
      expect(repo.toggleCalls, 0, reason: 'cancelling the confirm fires no toggle');
    });

    testWidgets('N1: confirming fires DONE exactly once', (t) async {
      final repo = await pumpLivePresence(t)
        ..toggleResult = const VendorStatusResult(
            vendorPresenceId: 'vp-1', oldStatus: 'LIVE', newStatus: 'CLOSED');

      await t.tap(find.text('Close for today'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(TextButton, 'Close for today'));
      await t.pumpAndSettle();

      expect(repo.toggleCalls, 1);
      expect(repo.lastCommand, VendorStatusCommand.done);
    });

    testWidgets('N1: OPEN/PAUSE/SOLD_OUT stay single-tap — no confirm dialog',
        (t) async {
      final repo = await pumpLivePresence(t)
        ..toggleResult = const VendorStatusResult(
            vendorPresenceId: 'vp-1', oldStatus: 'LIVE', newStatus: 'PAUSED');

      await t.tap(find.text('Pause'));
      await t.pumpAndSettle();

      // No dialog interposed; the RPC fired straight away.
      expect(find.text('Close your stall for today?'), findsNothing);
      expect(repo.toggleCalls, 1);
      expect(repo.lastCommand, VendorStatusCommand.pause);
    });

    // ---- N3: the toggle controller survives a context refetch (re-key hazard) ----
    testWidgets(
        'N3: a context refetch that changes status does not discard an advanced toggle',
        (t) async {
      final repo = FakeVendorRepo()
        ..toggleResult = const VendorStatusResult(
            vendorPresenceId: 'vp-1', oldStatus: 'LIVE', newStatus: 'PAUSED');
      // A mutable status the "resolver" reports; flipping it simulates a refetch that
      // changes ONLY the status for the SAME presence id.
      final ctxStatus = StateProvider<String>((ref) => 'LIVE');

      await _pump(t, [
        vendorRepositoryProvider.overrideWithValue(repo),
        openVendorTiersProvider(_gid).overrideWith((ref) async => [_tier()]),
        vendorConsoleContextProvider(_gid).overrideWith((ref) async =>
            VendorConsoleContext(
                vendorTeamId: 'team-1',
                termsTemplateId: 'terms-1',
                vendorPresenceId: 'vp-1',
                currentStatus: ref.watch(ctxStatus))),
      ]);

      // Vendor pauses → the controller advances locally to PAUSED.
      await t.tap(find.text('Pause'));
      await t.pumpAndSettle();
      expect(find.textContaining('Paused'), findsOneWidget);

      final container = ProviderScope.containerOf(
          t.element(find.byType(VendorConsoleScreen)));
      // Hold the toggle controller so the refetch's loading frame (which briefly
      // unwatches it) can't autoDispose it — isolating the N3 invariant from disposal.
      final held = container.listen(
          vendorToggleControllerProvider('vp-1'), (_, _) {});
      addTearDown(held.close);

      // The resolver refetches and now reports SOLD_OUT for the same presence id.
      // Pre-N3 (key carried the status) this re-keyed the family and threw away the
      // vendor's Pause; post-N3 (key = presence id alone) it is the SAME controller.
      container.read(ctxStatus.notifier).state = 'SOLD_OUT';
      container.invalidate(vendorConsoleContextProvider(_gid));
      await t.pumpAndSettle();

      expect(container.read(vendorToggleControllerProvider('vp-1')).currentStatus,
          'PAUSED',
          reason: 'the advanced toggle survives a status-only refetch (N3 fix)');
      expect(find.textContaining('Paused'), findsOneWidget,
          reason: 'display still reflects the controller, not the refetched status');
      expect(repo.toggleCalls, 1);
    });
  });
}
