// Tickets tab (§8) list — the read surface that turns held tickets into the
// list `tickets_screen.dart` renders. Covers the model parse, the status
// mapping, the load-bearing anon gate (signed-out never calls the
// authenticated-only my_tickets() → the §9.4 empty state, not an error), and the
// screen's four render states. No Supabase, no network — faked at the repo seam.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/tickets/my_tickets_providers.dart';
import 'package:zuka/features/tickets/my_tickets_repository.dart';
import 'package:zuka/features/tickets/tickets_screen.dart';

/// `autoRefreshToken: false` is REQUIRED (not cosmetic): a bare SupabaseClient
/// otherwise starts GoTrue's refresh Timer, which outlives the test and trips
/// `!timersPending`. The repo is always overridden, so the client is never used.
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

/// Fakes `my_tickets()` at the repo seam and counts calls, so the anon gate can
/// prove the RPC is NOT reached when signed out.
class _FakeRepo extends MyTicketsRepository {
  _FakeRepo(this._rows) : super(ZukaRpcClient(_dummy));
  _FakeRepo.throwing()
      : _rows = null,
        super(ZukaRpcClient(_dummy));

  final List<HeldTicket>? _rows;
  int listCalls = 0;

  @override
  Future<List<HeldTicket>> list() async {
    listCalls++;
    if (_rows == null) {
      throw const ZukaRpcException(userMessage: 'offline');
    }
    return _rows;
  }
}

/// Overrides the session AsyncNotifier to a fixed signed-in / signed-out value.
class _FakeSession extends OrganiserSession {
  _FakeSession(this._pid);
  final String? _pid;
  @override
  Future<String?> build() async => _pid;
}

Map<String, dynamic> _row({
  String status = 'ISSUED',
  bool isLive = false,
  String? venue = 'National Theatre',
}) =>
    {
      'ticket_id': 'tk-1',
      'ticket_ref': 'TKT-ABC123',
      'status': status,
      'qr_token': 'qr-1',
      'gathering_id': 'g-1',
      'gathering_title': 'Kampala Comedy Night',
      'venue_name': venue,
      'starts_at': '2026-07-21T20:00:00+00:00',
      'ends_at': '2026-07-21T23:00:00+00:00',
      'gathering_status': 'LIVE',
      'is_live': isLive,
    };

ProviderContainer _container({
  required String? personId,
  required MyTicketsRepository repo,
}) {
  final c = ProviderContainer(
    overrides: [
      organiserSessionProvider.overrideWith(() => _FakeSession(personId)),
      myTicketsRepositoryProvider.overrideWithValue(repo),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

Widget _app(ProviderContainer c) => UncontrolledProviderScope(
      container: c,
      child: MaterialApp(theme: ZukaTheme.dark, home: const TicketsScreen()),
    );

void main() {
  group('HeldTicket.fromRow', () {
    test('parses a full row, coercing timestamps to local DateTime', () {
      final t = HeldTicket.fromRow(_row());
      expect(t.ticketId, 'tk-1');
      expect(t.ticketRef, 'TKT-ABC123');
      expect(t.gatheringTitle, 'Kampala Comedy Night');
      expect(t.venueName, 'National Theatre');
      expect(t.startsAt, isNotNull);
      expect(t.endsAt, isNotNull);
      expect(t.gatheringStatus, 'LIVE');
      expect(t.isLive, isFalse);
    });

    test('tolerates a null venue and missing optionals without throwing', () {
      final row = _row(venue: null)
        ..remove('ends_at')
        ..remove('gathering_title');
      final t = HeldTicket.fromRow(row);
      expect(t.venueName, isNull);
      expect(t.endsAt, isNull);
      expect(t.gatheringTitle, 'Gathering'); // safe fallback
    });

    test('maps every held status to its kind (and unknown is forward-guarded)',
        () {
      expect(HeldTicket.fromRow(_row(status: 'PAYMENT_PENDING')).kind,
          HeldTicketStatus.pending);
      expect(HeldTicket.fromRow(_row(status: 'ISSUED')).kind,
          HeldTicketStatus.issued);
      expect(HeldTicket.fromRow(_row(status: 'CHECKED_IN')).kind,
          HeldTicketStatus.checkedIn);
      expect(HeldTicket.fromRow(_row(status: 'REFUNDED')).kind,
          HeldTicketStatus.unknown);
    });
  });

  group('myTicketsListProvider — the anon gate', () {
    test('signed OUT returns empty AND never calls my_tickets()', () async {
      final repo = _FakeRepo([HeldTicket.fromRow(_row())]);
      final c = _container(personId: null, repo: repo);

      final tickets = await c.read(myTicketsListProvider.future);

      expect(tickets, isEmpty);
      // Load-bearing: the authenticated-only RPC is never reached for anon.
      expect(repo.listCalls, 0);
    });

    test('signed IN returns the held tickets from the repo', () async {
      final repo = _FakeRepo([HeldTicket.fromRow(_row())]);
      final c = _container(personId: 'p-1', repo: repo);

      final tickets = await c.read(myTicketsListProvider.future);

      expect(tickets, hasLength(1));
      expect(tickets.single.gatheringTitle, 'Kampala Comedy Night');
      expect(repo.listCalls, 1);
    });
  });

  group('TicketsScreen render states', () {
    testWidgets('signed-in with a held ticket renders it (title + status pill)',
        (tester) async {
      final c = _container(
        personId: 'p-1',
        repo: _FakeRepo([HeldTicket.fromRow(_row(status: 'ISSUED'))]),
      );
      await tester.pumpWidget(_app(c));
      await tester.pumpAndSettle();

      expect(find.text('Kampala Comedy Night'), findsOneWidget);
      expect(find.text('Ticket ready'), findsOneWidget);
      expect(find.text('TKT-ABC123'), findsOneWidget);
      // The claim-looks-failed bug is gone: no empty-state copy over a held row.
      expect(find.text('No tickets yet — find something for tonight.'),
          findsNothing);
    });

    testWidgets('signed-out shows the §9.4 empty state, not a sign-in wall',
        (tester) async {
      final c = _container(personId: null, repo: _FakeRepo([]));
      await tester.pumpWidget(_app(c));
      await tester.pumpAndSettle();

      expect(find.text('No tickets yet — find something for tonight.'),
          findsOneWidget);
      expect(find.text('Back to Pulse'), findsOneWidget);
    });

    testWidgets('a read failure shows the retry state, never a fake empty',
        (tester) async {
      final c = _container(personId: 'p-1', repo: _FakeRepo.throwing());
      await tester.pumpWidget(_app(c));
      await tester.pumpAndSettle();

      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('No tickets yet — find something for tonight.'),
          findsNothing);
    });

    testWidgets('a PENDING ticket reads as processing, not ready',
        (tester) async {
      final c = _container(
        personId: 'p-1',
        repo: _FakeRepo([HeldTicket.fromRow(_row(status: 'PAYMENT_PENDING'))]),
      );
      await tester.pumpWidget(_app(c));
      await tester.pumpAndSettle();

      expect(find.text('Payment processing'), findsOneWidget);
      expect(find.text('Ticket ready'), findsNothing);
    });
  });
}
