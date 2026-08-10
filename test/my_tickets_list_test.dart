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
import 'package:zuka/features/organiser/auth_repository.dart';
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

  /// 1-based call index from which `list()` starts throwing — the flaky-3G
  /// refresh: the first load lands, the pull-to-refresh does not. Set it AFTER
  /// the first load to reproduce a failed refresh over a good list.
  int? failFromCall;

  @override
  Future<List<HeldTicket>> list() async {
    listCalls++;
    if (_rows == null || (failFromCall != null && listCalls >= failFromCall!)) {
      throw const ZukaRpcException(userMessage: 'offline');
    }
    return _rows!;
  }
}

/// Overrides the session AsyncNotifier to a fixed signed-in / signed-out value.
class _FakeSession extends OrganiserSession {
  _FakeSession(this._pid);
  final String? _pid;
  @override
  Future<String?> build() async => _pid;
}

/// Controls whether an auth session exists, independently of whether a Person
/// resolved. That gap is the whole point: `resolveCurrentPersonId()` degrades a
/// timeout/offline/RLS failure to null (RF002-F1), so "no person id" alone must
/// NOT be read as "signed out" — see the false-empty test below.
class _FakeAuth extends AuthRepository {
  _FakeAuth({required this.signedIn}) : super(_dummy);
  final bool signedIn;
  @override
  User? get currentUser => signedIn
      ? User.fromJson(<String, dynamic>{
          'id': 'u1',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'aud': 'authenticated',
          'created_at': '2026-07-08T00:00:00Z',
        })!
      : null;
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
  bool hasAuthSession = false,
}) {
  final c = ProviderContainer(
    overrides: [
      organiserSessionProvider.overrideWith(() => _FakeSession(personId)),
      myTicketsRepositoryProvider.overrideWithValue(repo),
      authRepositoryProvider
          .overrideWithValue(_FakeAuth(signedIn: hasAuthSession)),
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
      // REFUND_QUEUED is RETURNED by my_tickets() (S030) — real buyer money the
      // owner must be able to see is owed. It must never fall to `unknown`.
      expect(HeldTicket.fromRow(_row(status: 'REFUND_QUEUED')).kind,
          HeldTicketStatus.refundQueued);
      // The forward-guard needs a status the RPC genuinely never returns.
      // ('REFUNDED' is a poor probe: the row disappears once refunded.)
      expect(HeldTicket.fromRow(_row(status: 'SOME_FUTURE_STATE')).kind,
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

    // REGRESSION (RF031 HIGH-2). A Person IS signed in, but resolving their
    // person.id failed — a 3G timeout / RLS blip. `resolveCurrentPersonId()`
    // degrades that to null BY DESIGN (RF002-F1, so the host gate cannot hang),
    // so a naive `personId == null → []` renders "No tickets yet" to somebody
    // holding a ticket: the exact false-claim misreading this tab exists to
    // kill, entering through the session door instead of the RPC door. It must
    // surface as an error the tab can offer Retry on — never a silent empty.
    test('auth session present but person unresolved → error, NEVER a false empty',
        () async {
      final repo = _FakeRepo([HeldTicket.fromRow(_row())]);
      final c = _container(personId: null, repo: repo, hasAuthSession: true);
      // Retain the autoDispose provider across the read (known repo trap: a bare
      // read disposes it between reads).
      final sub = c.listen(myTicketsListProvider, (_, _) {});
      addTearDown(sub.close);

      await expectLater(
        c.read(myTicketsListProvider.future),
        throwsA(isA<ZukaRpcException>()),
      );
      // The anon gate still holds: no person id → the authenticated-only RPC is
      // never called, error path or not.
      expect(repo.listCalls, 0);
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

    // REGRESSION (RF031 HIGH-1). REFUND_QUEUED is real buyer money: the payment
    // was verified, the ticket could not be delivered, a human owes a refund.
    // S030 made it visible to its owner on purpose; rendering it as a grey "—"
    // shows money owed as a dash.
    testWidgets('a REFUND_QUEUED ticket reads as a refund owed, never a dash',
        (tester) async {
      final c = _container(
        personId: 'p-1',
        repo: _FakeRepo([HeldTicket.fromRow(_row(status: 'REFUND_QUEUED'))]),
        hasAuthSession: true,
      );
      await tester.pumpWidget(_app(c));
      await tester.pumpAndSettle();

      expect(find.text('Refund pending'), findsOneWidget);
      expect(find.text('—'), findsNothing);
      // Legal condition (RPC contract): the copy says *refund* — never credit,
      // balance, or wallet (the ZUKA wallet is frozen).
      expect(find.textContaining('credit'), findsNothing);
      expect(find.textContaining('balance'), findsNothing);
      expect(find.textContaining('wallet'), findsNothing);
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

    // TEETH (RF031 MED-3 · A-03). A refresh driven by `ref.invalidate` retains
    // the previous value (`copyWithPrevious`), so a FAILED refresh is
    // `hasValue && hasError`. The pre-fix `when()` (`skipError: false`) handed
    // that to the error branch and tore the held rows down — a Person standing
    // at a venue door on 3G reads a full-screen wifi-off state as "my tickets
    // are gone", while the rows are still sitting in the provider. A-03:
    // "error keeps showing the last list ('your saved tickets are safe') — the
    // list never blanks over a fetch failure."
    testWidgets('a FAILED refresh keeps the good list, with a retry ribbon',
        (tester) async {
      final repo = _FakeRepo([HeldTicket.fromRow(_row())]);
      final c = _container(personId: 'p-1', repo: repo, hasAuthSession: true);
      await tester.pumpWidget(_app(c));
      await tester.pumpAndSettle();
      expect(find.text('Kampala Comedy Night'), findsOneWidget);

      // Exactly what `onRefresh` does — and the refresh now fails.
      repo.failFromCall = 2;
      c.invalidate(myTicketsListProvider);
      await tester.pumpAndSettle();

      // The refresh really re-ran and really failed...
      expect(repo.listCalls, 2);
      expect(c.read(myTicketsListProvider).hasError, isTrue);
      // ...and the held ticket is STILL on screen.
      expect(find.text('Kampala Comedy Night'), findsOneWidget);
      expect(find.text('TKT-ABC123'), findsOneWidget);
      // The failure is admitted, quietly and non-destructively, with the same
      // Retry the full-screen state offers.
      expect(find.text("Couldn't refresh — your saved tickets are safe."),
          findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      // The full-screen error state did NOT win.
      expect(find.textContaining("Can't load your tickets right now"),
          findsNothing);
    });

    // The same defect through the real gesture — and the reason `onRefresh`
    // swallows: an escaping error there is an unhandled zone error, which the
    // test framework fails on.
    testWidgets('a failed pull-to-refresh GESTURE keeps the rows on screen',
        (tester) async {
      // Enough rows to make the list overscrollable so the indicator arms.
      final repo = _FakeRepo(
        [for (var i = 0; i < 12; i++) HeldTicket.fromRow(_row())],
      );
      final c = _container(personId: 'p-1', repo: repo, hasAuthSession: true);
      await tester.pumpWidget(_app(c));
      await tester.pumpAndSettle();
      expect(find.text('Kampala Comedy Night'), findsWidgets);

      repo.failFromCall = 2;
      await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
      await tester.pumpAndSettle();

      expect(repo.listCalls, 2);
      expect(find.text('Kampala Comedy Night'), findsWidgets);
      expect(find.text("Couldn't refresh — your saved tickets are safe."),
          findsOneWidget);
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
