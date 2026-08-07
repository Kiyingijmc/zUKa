// N-1 client compatibility, detective slice — client-side contract surface.
//
// Spec: docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md
// Plan: docs/superpowers/plans/2026-08-07-n1-client-compatibility-detective.md
// Row:  CONCEPT_Operational_Readiness_Register.md §2.1

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_contract.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';

void main() {
  group('contract version', () {
    test('is a positive monotonic integer', () {
      expect(kZukaContractVersion, greaterThanOrEqualTo(1));
    });
  });

  group('guarded set', () {
    test('contains the money and entry paths', () {
      expect(kContractGuardedRpcs, contains('initiate_ticket_purchase'));
      expect(kContractGuardedRpcs, contains('confirm_ticket_payment'));
      expect(kContractGuardedRpcs, contains('claim_free_ticket'));
      expect(kContractGuardedRpcs, contains('check_in_ticket'));
      expect(kContractGuardedRpcs, contains('go_live'));
    });

    test('never guards an open path — zero-login discovery is a sacred proof',
        () {
      for (final fn in kContractOpenRpcs) {
        expect(kContractGuardedRpcs, isNot(contains(fn)),
            reason: '$fn is an open path and must never be version-walled');
      }
    });

    test('my_tickets stays open — a stale ticket beats no ticket at the gate',
        () {
      expect(kContractOpenRpcs, contains('my_tickets'));
      expect(kContractGuardedRpcs, isNot(contains('my_tickets')));
    });

    test('discovery_feed stays open — the zero-login proof must not regress',
        () {
      expect(kContractOpenRpcs, contains('discovery_feed'));
      expect(kContractGuardedRpcs, isNot(contains('discovery_feed')));
    });
  });

  group('ZK426 mapping', () {
    test('maps to upgrade copy, not the generic line', () {
      final e = PostgrestException(
        message: 'Update ZUKA to continue — this version is out of date.',
        code: 'ZK426',
      );
      final mapped =
          ZukaRpcClient.mapPostgrestError('go_live', e, StackTrace.empty);

      expect(mapped.rawCode, 'ZK426');
      expect(mapped.userMessage, contains('Update'));
      expect(mapped.userMessage, isNot(contains('Something went wrong')));
      expect(mapped.isNetwork, isFalse);
    });

    test('falls back to default copy when the server sends no message', () {
      final e = PostgrestException(message: '', code: 'ZK426');
      final mapped =
          ZukaRpcClient.mapPostgrestError('go_live', e, StackTrace.empty);

      expect(mapped.userMessage, contains('Update ZUKA to continue'));
    });

    test('42501 still maps to the generic line — the old meaning is intact',
        () {
      final e = PostgrestException(message: 'permission denied', code: '42501');
      final mapped =
          ZukaRpcClient.mapPostgrestError('go_live', e, StackTrace.empty);

      expect(mapped.rawCode, '42501');
      expect(mapped.userMessage, contains('Something went wrong'));
    });
  });
}
