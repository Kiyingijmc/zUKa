// F037 · SB-1 — the Smart Bucket credential screen (`/tickets/:ticketId`).
//
// Two layers, both without a device or a backend:
//   1. `resolveBucketContext` — the DRL-1 rule-based state machine, a pure
//      function, so all five states + the window edges are exhaustively provable.
//   2. The screen — that each state renders what it claims, that the "Also in
//      your bucket" list is genuinely non-interactive, that there is no
//      countdown/refresh affordance anywhere, that FLAG_SECURE and the
//      brightness override are driven on entry and released on exit, and — the
//      load-bearing one — that an UNFULFILLED credential seam degrades honestly
//      instead of drawing a code that would return RED at a real door.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/motion.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/tickets/bucket_context.dart';
import 'package:zuka/features/tickets/bucket_credential_providers.dart';
import 'package:zuka/features/tickets/bucket_credential_source.dart';
import 'package:zuka/features/tickets/bucket_qr.dart';
import 'package:zuka/features/tickets/my_tickets_providers.dart';
import 'package:zuka/features/tickets/my_tickets_repository.dart';
import 'package:zuka/features/tickets/ticket_detail_screen.dart';
import 'package:zuka/features/tickets/ticket_status_pill.dart';

const _secureChannel = MethodChannel('africa.zuka.zuka/secure_window');
const _brightnessChannel = MethodChannel('africa.zuka.zuka/screen_brightness');

/// The clock every fixture below is anchored to.
///
/// This MUST track the real clock. The pure-`BucketContext` tests inject it
/// (`now: _now`) and would be happy with any fixed instant, but the
/// `testWidgets` cases go through `BucketDetailScreen`, which builds its
/// context with `now: DateTime.now()` (ticket_detail_screen.dart) — there is no
/// clock seam to override. A hardcoded anchor therefore does not freeze time
/// for those tests; it only decides how long they keep passing.
///
/// It was `DateTime(2026, 7, 25, 20)`. Fixtures four and five days ahead of that
/// were genuinely upcoming when written on 07-25 and silently became finished
/// gatherings on 07-29, taking the UPCOMING credential card and the
/// "Also in your bucket" list down with them — green for four days, then red
/// for a reason nothing in the diff explained.
///
/// Keep offsets coarse. The narrowest margin here is a +30min start against
/// `kBucketDoorsOpenLead` of 2h, so ~90min of headroom absorbs any drift
/// between this initialiser and the widget's own `DateTime.now()`.
final _now = DateTime.now();

HeldTicket _t({
  String id = 'tk-1',
  String status = 'ISSUED',
  String title = 'Nyege Nyege Warm-Up',
  bool isLive = false,
  DateTime? startsAt,
  DateTime? endsAt,
  String ref = 'ZKA-TKT-0001',
  String? gatheringStatus,
}) =>
    HeldTicket(
      ticketId: id,
      ticketRef: ref,
      status: status,
      gatheringId: 'g-$id',
      gatheringTitle: title,
      venueName: 'National Theatre',
      startsAt: startsAt,
      endsAt: endsAt,
      gatheringStatus: gatheringStatus ?? (isLive ? 'LIVE' : 'PUBLISHED'),
      isLive: isLive,
    );

/// READY / UPCOMING built off the **real** clock.
///
/// `TicketDetailScreen` resolves its context from `DateTime.now()`, not from
/// [_now], so any test whose subject is the READY↔UPCOMING distinction (rather
/// than the pure resolver) has to anchor its times to the wall clock or it is
/// asserting against whichever side of the drift today happens to fall on.
/// READY leans on `is_live`, which wins outright; UPCOMING sits well beyond
/// [kBucketDoorsOpenLead] and well short of the assumed run time.
HeldTicket _readyTicket() => _t(isLive: true, startsAt: DateTime.now());
HeldTicket _upcomingTicket() =>
    _t(startsAt: DateTime.now().add(const Duration(days: 3)));

/// A seam that DELIVERS — the future in which `get_bucket_credential()` exists.
class _FulfilledSource implements BucketCredentialSource {
  const _FulfilledSource();
  @override
  Future<String> fetch() async => 'ZUKA:BKT:v1:bref-abc:nonce-123:sig-deadbeef';
}

/// The seam as it actually is today: `get_bucket_credential()` is not built.
class _UnfulfilledSource implements BucketCredentialSource {
  const _UnfulfilledSource();
  @override
  Future<String> fetch() async =>
      throw const BucketCredentialUnavailable('not built');
}

/// A seam that fails for a reason that may pass (3G at the door), NOT because
/// the RPC is missing — the screen must offer a retry for this one.
class _UnreachableSource implements BucketCredentialSource {
  const _UnreachableSource();
  @override
  Future<String> fetch() async =>
      throw const ZukaRpcException(userMessage: 'offline', isNetwork: true);
}

/// A seam that returns a string the server should never have produced. The shape
/// check must turn it into the honest unavailable state — never a painted code.
class _MalformedSource implements BucketCredentialSource {
  const _MalformedSource();
  @override
  Future<String> fetch() async => 'not-a-bucket-credential';
}

/// A resolved identity. `bucketCredentialProvider` watches the session (RF037-5)
/// so a credential can never outlive the Person it belongs to; widget tests have
/// no Supabase client, so the real [OrganiserSession] cannot build here.
class _StubSession extends OrganiserSession {
  @override
  Future<String?> build() async => 'person-1';
}

/// A seam that never answers — the credential future stays pending, so the
/// loading branch can be held open for as long as a test needs it.
class _PendingSource implements BucketCredentialSource {
  const _PendingSource();
  @override
  Future<String> fetch() => Completer<String>().future;
}

/// A seam that COUNTS its fetches, so a test can prove the credential re-resolves
/// on a session change rather than serving a stale one (RF037-5).
class _CountingSource implements BucketCredentialSource {
  int calls = 0;
  @override
  Future<String> fetch() async {
    calls++;
    return 'ZUKA:BKT:v1:bref-$calls:nonce-x:sig-y';
  }
}

/// A throwaway client (`autoRefreshToken: false` avoids GoTrue's leaking refresh
/// timer). Only [AuthRepository.hasAuthSession] is exercised — the screen's
/// discriminator between a signed-out holder and a genuinely-missing ticket
/// (RF037-A); nothing else on the repository is reached from this screen.
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

class _FakeAuth extends AuthRepository {
  _FakeAuth({required bool signedIn})
      : _signedIn = signedIn,
        super(_dummy);
  final bool _signedIn;
  @override
  bool get hasAuthSession => _signedIn;
}

/// Records both native channels so the security + brightness edges are
/// observable. Returns the call log for each.
({List<MethodCall> secure, List<MethodCall> bright}) _mockChannels() {
  final secure = <MethodCall>[];
  final bright = <MethodCall>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_secureChannel, (c) async {
    secure.add(c);
    return null;
  });
  messenger.setMockMethodCallHandler(_brightnessChannel, (c) async {
    bright.add(c);
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(_secureChannel, null);
    messenger.setMockMethodCallHandler(_brightnessChannel, null);
  });
  return (secure: secure, bright: bright);
}

Widget _app({
  required String ticketId,
  required List<HeldTicket> tickets,
  BucketCredentialSource source = const _FulfilledSource(),
  bool readFails = false,
  // Signed-OUT by default is false, so every existing state test keeps its
  // signed-IN reading (RF037-A discriminates the two EMPTY causes on this).
  bool signedOut = false,
  // When given, the held set is read from this provider instead of `tickets`,
  // so a test can change it WHILE the screen is mounted (a check-in arriving at
  // the gate) rather than only across a fresh pump.
  StateProvider<List<HeldTicket>>? live,
  // A NON-reactive read of the held set: the override calls this each time it
  // recomputes but never watches it, so a test can change the underlying data
  // and prove that only an explicit re-read (the resume handler) picks it up
  // (RF037-6).
  List<HeldTicket> Function()? readTickets,
  // Emit the held set SYNCHRONOUSLY — `AsyncData` with no intervening
  // `AsyncLoading`. The async default is the real shape and every other test
  // keeps it, including its loading frame; but that frame swaps the body for
  // `_BucketSkeleton` on every re-read, which unmounts and remounts
  // `_CredentialArea`. A test whose subject is what happens to a credential area
  // that STAYS mounted across a state change therefore has to close that window
  // (RF037-D).
  bool synchronousRead = false,
}) =>
    ProviderScope(
      overrides: [
        if (synchronousRead)
          myTicketsListProvider.overrideWith(
            (ref) => live != null ? ref.watch(live) : tickets,
          )
        else
          myTicketsListProvider.overrideWith((ref) async {
            if (readFails) {
              throw const ZukaRpcException(userMessage: 'offline');
            }
            if (readTickets != null) return readTickets();
            return live != null ? ref.watch(live) : tickets;
          }),
        bucketCredentialSourceProvider.overrideWithValue(source),
        organiserSessionProvider.overrideWith(_StubSession.new),
        authRepositoryProvider.overrideWithValue(_FakeAuth(signedIn: !signedOut)),
      ],
      child: MaterialApp.router(
        theme: ZukaTheme.dark,
        routerConfig: GoRouter(
          initialLocation: '/tickets/$ticketId',
          routes: [
            GoRoute(
              path: '/tickets',
              builder: (_, _) => const Scaffold(body: Text('tickets root')),
              routes: [
                GoRoute(
                  path: ':ticketId',
                  builder: (_, s) =>
                      TicketDetailScreen(ticketId: s.pathParameters['ticketId']!),
                ),
              ],
            ),
          ],
        ),
      ),
    );

/// Pumps past the `my_tickets()` future + the credential future without
/// `pumpAndSettle` (the shimmer is an infinite controller by design).
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 10));
  }
}

void main() {
  setUp(() => zukaReduceMotion = true);
  tearDown(() => zukaReduceMotion = false);

  group('resolveBucketContext — DRL-1 rules, pure function', () {
    test('READY: ISSUED + the gathering is LIVE', () {
      final c = resolveBucketContext(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now.subtract(const Duration(hours: 1)))],
        now: _now,
      );
      expect(c.state, BucketCardState.ready);
      expect(c.offersCredential, isTrue);
    });

    test('READY: ISSUED + inside the doors-open lead, not yet LIVE', () {
      final c = resolveBucketContext(
        ticketId: 'tk-1',
        tickets: [_t(startsAt: _now.add(const Duration(minutes: 30)))],
        now: _now,
      );
      expect(c.state, BucketCardState.ready);
    });

    test('UPCOMING: ISSUED but the doors-open lead has not begun', () {
      final c = resolveBucketContext(
        ticketId: 'tk-1',
        tickets: [
          _t(startsAt: _now.add(kBucketDoorsOpenLead + const Duration(minutes: 1)))
        ],
        now: _now,
      );
      expect(c.state, BucketCardState.upcoming);
      expect(c.windowClosed, isFalse);
      // A quieter code, but still a code — the ticket is real and held.
      expect(c.offersCredential, isTrue);
    });

    test('UPCOMING + windowClosed: an ISSUED ticket whose gathering has ended '
        'offers NO code (a dead QR returns RED — the EMPTY ruling generalises)',
        () {
      final c = resolveBucketContext(
        ticketId: 'tk-1',
        tickets: [
          _t(
            startsAt: _now.subtract(const Duration(days: 2)),
            endsAt: _now.subtract(const Duration(days: 2))
                .add(const Duration(hours: 3)),
          )
        ],
        now: _now,
      );
      expect(c.state, BucketCardState.upcoming);
      expect(c.windowClosed, isTrue);
      expect(c.offersCredential, isFalse);
    });

    test('a CANCELLED gathering never offers a code, even inside the '
        'doors-open lead — the hard status beats the clock', () {
      final c = resolveBucketContext(
        ticketId: 'tk-1',
        tickets: [
          _t(
            startsAt: _now.add(const Duration(minutes: 30)),
            gatheringStatus: 'CANCELLED',
          )
        ],
        now: _now,
      );
      expect(c.state, BucketCardState.upcoming);
      expect(c.offersCredential, isFalse);
      expect(c.gatheringCancelled, isTrue);
    });

    test('an ENDED/CLOSED gathering is closed by status alone, whatever its '
        'times say', () {
      for (final s in ['ENDED', 'CLOSED']) {
        final c = resolveBucketContext(
          ticketId: 'tk-1',
          // Times that would otherwise read as "starting in 30 minutes".
          tickets: [
            _t(startsAt: _now.add(const Duration(minutes: 30)), gatheringStatus: s)
          ],
          now: _now,
        );
        expect(c.offersCredential, isFalse, reason: s);
        expect(c.windowClosed, isTrue, reason: s);
        expect(c.gatheringCancelled, isFalse, reason: s);
      }
    });

    test('CHECKED-IN: status wins over every time signal', () {
      final c = resolveBucketContext(
        ticketId: 'tk-1',
        tickets: [_t(status: 'CHECKED_IN', isLive: true, startsAt: _now)],
        now: _now,
      );
      expect(c.state, BucketCardState.checkedIn);
      expect(c.offersCredential, isFalse);
    });

    test('PENDING: PAYMENT_PENDING, REFUND_QUEUED and an untaught status all '
        'collapse to the not-admitting state — never a bucket QR', () {
      for (final s in ['PAYMENT_PENDING', 'REFUND_QUEUED', 'SOME_FUTURE_STATE']) {
        final c = resolveBucketContext(
          ticketId: 'tk-1',
          tickets: [_t(status: s, isLive: true, startsAt: _now)],
          now: _now,
        );
        expect(c.state, BucketCardState.pending, reason: s);
        expect(c.offersCredential, isFalse, reason: s);
      }
    });

    test('EMPTY: the routed ticket is not in this caller\'s rows', () {
      final c = resolveBucketContext(
        ticketId: 'tk-missing',
        tickets: [_t(id: 'tk-1', startsAt: _now)],
        now: _now,
      );
      expect(c.state, BucketCardState.empty);
      expect(c.primary, isNull);
      expect(c.offersCredential, isFalse);
    });

    test('never claims the door is open on unknown times', () {
      final c = resolveBucketContext(
        ticketId: 'tk-1',
        tickets: [_t(startsAt: null, endsAt: null)],
        now: _now,
      );
      expect(c.state, BucketCardState.upcoming);
      // Unknown times must not be read as "finished" either.
      expect(c.windowClosed, isFalse);
    });

    test('"Also in your bucket" excludes the primary and finished gatherings',
        () {
      final c = resolveBucketContext(
        ticketId: 'tk-1',
        tickets: [
          _t(id: 'tk-1', startsAt: _now),
          _t(id: 'tk-2', title: 'Later', startsAt: _now.add(const Duration(days: 3))),
          _t(
            id: 'tk-3',
            title: 'Long over',
            startsAt: _now.subtract(const Duration(days: 9)),
            endsAt: _now.subtract(const Duration(days: 9))
                .add(const Duration(hours: 2)),
          ),
        ],
        now: _now,
      );
      expect(c.alsoInBucket.map((t) => t.ticketId), ['tk-2']);
    });
  });

  group('the screen — five states off my_tickets()', () {
    testWidgets('READY renders a real code from the seam', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
      ));
      await _settle(t);

      expect(find.byType(BucketQr), findsOneWidget);
      expect(find.byType(PrettyQrView), findsOneWidget);
      expect(find.text('Raise this at the door.'), findsOneWidget);
    });

    testWidgets('UPCOMING renders the same code, quieter', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(startsAt: _now.add(const Duration(days: 4)))],
      ));
      await _settle(t);

      expect(find.byType(BucketQr), findsOneWidget);
      expect(find.text('Not yet — raise this when you arrive.'), findsOneWidget);
    });

    testWidgets('a CANCELLED gathering says so — never "finished", because '
        'nothing happened', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [
          _t(
            startsAt: _now.add(const Duration(minutes: 30)),
            gatheringStatus: 'CANCELLED',
          )
        ],
      ));
      await _settle(t);

      expect(find.text('This gathering was cancelled.'), findsOneWidget);
      expect(find.text('This gathering has finished.'), findsNothing);
      expect(find.byType(BucketQr), findsNothing);
    });

    testWidgets('CHECKED-IN confirms, and offers no code', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(status: 'CHECKED_IN', isLive: true, startsAt: _now)],
      ));
      await _settle(t);

      expect(find.text("You're in."), findsOneWidget);
      // The header pill is SUPPRESSED here (§22.12 R3, applied F041): the tick
      // and "You're in." already carry the verdict, and a "Checked in" pill
      // above them is the same fact twice, in a second tense. This assertion
      // was `findsOneWidget` until F041 — it encoded the divergence.
      expect(find.text('Checked in'), findsNothing);
      expect(find.byType(TicketStatusPill), findsNothing);
      expect(find.byType(BucketQr), findsNothing);
      expect(find.byType(PrettyQrView), findsNothing);
    });

    testWidgets('PENDING wears the existing status pill and offers no code',
        (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(status: 'PAYMENT_PENDING', startsAt: _now)],
      ));
      await _settle(t);

      expect(find.text('Payment processing'), findsOneWidget);
      expect(find.byType(BucketQr), findsNothing);
    });

    testWidgets('REFUND_QUEUED reads as an owed refund, still no code',
        (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(status: 'REFUND_QUEUED', startsAt: _now)],
      ));
      await _settle(t);

      expect(find.text('Refund pending'), findsOneWidget);
      expect(find.byType(BucketQr), findsNothing);
    });

    testWidgets('an UNTAUGHT status declines to describe itself — no code, and '
        'no claim about a state this client cannot read', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(status: 'SOME_FUTURE_STATE', startsAt: _now)],
      ));
      await _settle(t);

      expect(find.text('No entry code for this ticket.'), findsOneWidget);
      expect(find.textContaining('still being settled'), findsNothing);
      expect(find.byType(BucketQr), findsNothing);
    });

    testWidgets('EMPTY shows no prominent QR', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-gone',
        tickets: [_t(id: 'tk-1', startsAt: _now)],
      ));
      await _settle(t);

      expect(find.textContaining("can't find that ticket"), findsOneWidget);
      expect(find.byType(BucketQr), findsNothing);
    });

    testWidgets('a read failure is never a fake empty bucket', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(ticketId: 'tk-1', tickets: [], readFails: true));
      await _settle(t);

      // "Try again", not "Retry" — one label for one action (§22.7, applied
      // F041). This assertion said 'Retry' until F041.
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.byType(BucketQr), findsNothing);
    });
  });

  group('reveal discipline — the seam is the ONLY source of a credential', () {
    testWidgets('an UNFULFILLED seam degrades honestly: no QR, no fabricated '
        'credential, no crash', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
        source: const _UnfulfilledSource(),
      ));
      await _settle(t);

      // The load-bearing assertion: nothing scannable is drawn.
      expect(find.byType(BucketQr), findsNothing);
      expect(find.byType(PrettyQrView), findsNothing);
      expect(t.takeException(), isNull);
      // And the screen says so, rather than looking broken.
      expect(find.textContaining("bucket code isn't available yet"),
          findsOneWidget);
      // The ticket_ref shown instead is a real server-issued reference, and the
      // copy never claims it admits anyone.
      expect(find.text('ZKA-TKT-0001'), findsOneWidget);
      // …and says out loud that the reference is not a way in, so nobody trains
      // gate staff to accept a string anyone can type.
      expect(find.textContaining('not an entry code'), findsOneWidget);
      // …and STOPS there. It must never instruct the holder toward a capability
      // that does not exist: there is no lookup/search surface in the scanner
      // client, no organiser attendee list, and `check_in_ticket` matches on
      // `qr_token` alone — so "ask staff to look you up by name" strands someone
      // at a gate acting on an instruction nobody can honour (RF037-1).
      expect(find.textContaining('look you up'), findsNothing);
      expect(find.textContaining('Ask staff'), findsNothing);
    });

    testWidgets('a MALFORMED server string is refused by the shape check and '
        'never painted', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
        source: const _MalformedSource(),
      ));
      await _settle(t);

      expect(find.byType(BucketQr), findsNothing);
      expect(find.byType(PrettyQrView), findsNothing);
      expect(t.takeException(), isNull);
      expect(find.textContaining("bucket code isn't available yet"),
          findsOneWidget);
    });

    testWidgets('a TRANSIENT failure offers a retry — "not built" does not',
        (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
        source: const _UnreachableSource(),
      ));
      await _settle(t);

      expect(find.byType(BucketQr), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.textContaining("bucket code isn't available yet"),
          findsNothing);
    });

    testWidgets('the rendered code is EXACTLY the seam\'s string — the screen '
        'never derives or pads credential content', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
      ));
      await _settle(t);

      final qr = t.widget<BucketQr>(find.byType(BucketQr));
      expect(qr.credential.value, 'ZUKA:BKT:v1:bref-abc:nonce-123:sig-deadbeef');
    });
  });

  group('rotation cadence must not become a channel (design §3.2 / §6)', () {
    // The shimmer period is a single top-level const consumed unconditionally by
    // `BucketShimmer`, which takes no parameter but its child — so the rate
    // cannot vary by bucket, by Person, or by state. These assertions pin the
    // observable half: the constant itself, and the absence of every affordance
    // that would leak freshness.
    test('the period is one constant for every bucket', () {
      expect(kBucketShimmerPeriod, const Duration(milliseconds: 2400));
      // …and it is the named motion token, not a widget-local number
      // (zuka-designer R2, RF037-8). A token is still a compile-time constant,
      // so the security property is preserved: the rate cannot be derived from
      // bucket, Person or state.
      expect(kBucketShimmerPeriod, ZukaMotion.credentialBreath);
    });

    testWidgets('no countdown, no next-rotation time, no refresh affordance',
        (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
      ));
      await _settle(t);

      expect(find.byType(BucketShimmer), findsOneWidget);
      expect(find.byIcon(Icons.refresh), findsNothing);
      expect(find.byIcon(Icons.autorenew), findsNothing);
      for (final word in [
        'Refresh',
        'Expires',
        'expires',
        'Rotates',
        'rotates',
        'seconds',
        'Valid for',
      ]) {
        expect(find.textContaining(word), findsNothing, reason: word);
      }
    });

    testWidgets('the shimmer runs at a constant rate and never mutates the code',
        (t) async {
      zukaReduceMotion = false; // exercise the real repeating controller
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
      ));
      await _settle(t);

      final before = t.widget<BucketQr>(find.byType(BucketQr)).credential.value;
      await t.pump(kBucketShimmerPeriod);
      await t.pump(kBucketShimmerPeriod);
      final after = t.widget<BucketQr>(find.byType(BucketQr)).credential.value;

      // Three periods of animation change nothing about what is presented — the
      // shimmer is cosmetic, and rotation is a SERVER event, not a client timer.
      expect(after, before);
      expect(t.takeException(), isNull);

      // Unmount before the test ends so the repeating controller is disposed
      // rather than tripping the framework's active-ticker assertion.
      await t.pumpWidget(const MaterialApp(home: Scaffold()));
    });
  });

  group('"Also in your bucket" is informational, never a selector', () {
    testWidgets('lists the other live/upcoming tickets with NO tap affordance',
        (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        // An UPCOMING primary — READY deliberately suppresses the list (below).
        ticketId: 'tk-1',
        tickets: [
          _t(id: 'tk-1', startsAt: _now.add(const Duration(days: 5))),
          _t(id: 'tk-2', title: 'Kampala Sundowner', startsAt: _now.add(const Duration(days: 2))),
        ],
      ));
      await _settle(t);

      expect(find.text('Also in your bucket'), findsOneWidget);
      expect(find.text('Kampala Sundowner'), findsOneWidget);

      // The body is NOT lazily built (RF037-7). A `ListView` disposes children
      // that scroll past the cache extent — which here would drop the brightness
      // override and dispose the credential future mid-gate, then re-fetch on
      // scroll back. This is the exact state that would carry enough rows to
      // reach that edge, so the tooth belongs here.
      expect(find.byType(ListView), findsNothing);

      // The holder never picks a ticket: no gesture surface anywhere in the list.
      final list = find.byKey(const Key('also-in-your-bucket'));
      expect(list, findsOneWidget);
      expect(find.descendant(of: list, matching: find.byType(InkWell)),
          findsNothing);
      expect(find.descendant(of: list, matching: find.byType(GestureDetector)),
          findsNothing);
      expect(find.descendant(of: list, matching: find.byType(ButtonStyleButton)),
          findsNothing);
    });

    testWidgets('absent when there is nothing else to mention', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
      ));
      await _settle(t);

      expect(find.text('Also in your bucket'), findsNothing);
    });

    testWidgets('SUPPRESSED in READY — the one state where the phone is held '
        'out to an untrusted gate operator', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [
          _t(id: 'tk-1', isLive: true, startsAt: _now),
          _t(id: 'tk-2', title: 'Kampala Sundowner', startsAt: _now.add(const Duration(days: 2))),
        ],
      ));
      await _settle(t);

      // The code IS shown…
      expect(find.byType(BucketQr), findsOneWidget);
      // …and the other gathering's title is NOT legible beneath it.
      expect(find.text('Also in your bucket'), findsNothing);
      expect(find.text('Kampala Sundowner'), findsNothing);
    });
  });

  // The four §22 rulings that were produced by the design gate at F037 and then
  // filed rather than applied (RF037-G). None is a founder reversal: an
  // accessibility defect, a duplicated-hierarchy layout call, a copy
  // inconsistency, and a WCAG floor. Each one gets the assertion that would
  // catch it coming back.
  group('§22 rulings applied (RF037-G)', () {
    testWidgets('an UNTAUGHT status is named in WORDS, never a bare dash',
        (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(status: 'SOME_FUTURE_STATE', startsAt: _now)],
      ));
      await _settle(t);

      // A screen reader announces nothing for `—`, and a sighted Person reads
      // punctuation with no meaning — on the one pill whose whole job is to
      // admit the state is unreadable (§22.12 R3).
      expect(find.text('Status unavailable'), findsOneWidget);
      expect(find.text('—'), findsNothing);
    });

    testWidgets('the CHECKED-IN card suppresses the header pill — and every '
        'other card state still wears it', (t) async {
      _mockChannels();
      // One persistent tree, driven by a `live` StateProvider — matching the
      // "state change WHILE mounted" pattern proved safe below (`the brightness
      // ref-count survives…`). Re-pumping a fresh `_app()` per state here
      // constructs a brand-new GoRouter + ProviderScope each time, which never
      // settles to the routed screen (confirmed: even 20 extra pump cycles left
      // the pill unmounted) — a go_router re-construction fragility, not
      // anything this test is trying to prove.
      final live = StateProvider<List<HeldTicket>>(
        (ref) => [_t(status: 'CHECKED_IN', isLive: true, startsAt: _now)],
      );
      await t.pumpWidget(_app(ticketId: 'tk-1', tickets: const [], live: live));
      await _settle(t);
      // CHECKED-IN: no pill anywhere on the card.
      expect(find.byType(TicketStatusPill), findsNothing);

      void setTickets(List<HeldTicket> tickets) {
        ProviderScope.containerOf(
          t.element(find.byType(TicketDetailScreen)),
          listen: false,
        ).read(live.notifier).state = tickets;
      }

      // READY — the list is suppressed here, so exactly one pill means the
      // header's.
      setTickets([_t(isLive: true, startsAt: _now)]);
      await _settle(t);
      expect(find.byType(TicketStatusPill), findsOneWidget);
      expect(find.text('Ticket ready'), findsOneWidget);

      // UPCOMING.
      setTickets([_t(startsAt: _now.add(const Duration(days: 5)))]);
      await _settle(t);
      expect(find.byType(TicketStatusPill), findsOneWidget);

      // PENDING.
      setTickets([_t(status: 'PAYMENT_PENDING', startsAt: _now)]);
      await _settle(t);
      expect(find.byType(TicketStatusPill), findsOneWidget);
      expect(find.text('Payment processing'), findsOneWidget);
    });

    testWidgets('the suppression is the CARD\'s, not the pill\'s — a CHECKED_IN '
        'ticket in "Also in your bucket" still wears one', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        // UPCOMING primary, so the informational list is shown.
        ticketId: 'tk-1',
        tickets: [
          _t(id: 'tk-1', startsAt: _now.add(const Duration(days: 5))),
          _t(
            id: 'tk-2',
            title: 'Kampala Sundowner',
            status: 'CHECKED_IN',
            isLive: true,
            startsAt: _now,
          ),
        ],
      ));
      await _settle(t);

      // One in the primary header, one in the row — the ruling removes the
      // duplicated verdict on the CHECKED-IN card only.
      expect(find.byType(TicketStatusPill), findsNWidgets(2));
      final list = find.byKey(const Key('also-in-your-bucket'));
      expect(
        find.descendant(of: list, matching: find.text('Checked in')),
        findsOneWidget,
      );
    });

    // Split in two (rather than one test re-pumping a second `_app()`):
    // credential-level and screen-level failures are two independent static
    // overrides (`bucketCredentialSourceProvider` vs `myTicketsListProvider`),
    // not a single reactive `live` transition, and re-pumping a fresh `_app()`
    // mid-test is the confirmed-fragile pattern above.
    testWidgets('ONE retry label: a transient CREDENTIAL failure says '
        '"Try again" (already conformed)', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
        source: const _UnreachableSource(),
      ));
      await _settle(t);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('ONE retry label: a SCREEN read failure says "Try again" too '
        '(said "Retry" until F041)', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(ticketId: 'tk-1', tickets: [], readFails: true));
      await _settle(t);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });

    // §22.9: "Stock `OutlinedButton` height is under the floor — the developer
    // must pin it." `_BucketSignedOut` was already pinned at F037 and is
    // included so the floor is proven for every button this screen can show.
    //
    // TWO assertions, deliberately, because either alone is weak. Material's
    // default `MaterialTapTargetSize.padded` wraps a `ButtonStyleButton` in a
    // 48dp minimum hit box, so measuring the button's own render box would very
    // likely read ≥48 even on a STOCK button — a green test proving nothing.
    // So: measure the rendered box (the WCAG 2.5.5 property itself), AND require
    // the explicit pin to still be there, so deleting a `SizedBox` fails here
    // rather than silently reverting the ruling.
    Future<void> expectFloor(WidgetTester t, String label) async {
      await _settle(t);
      final button = find.widgetWithText(OutlinedButton, label);
      expect(button, findsOneWidget, reason: 'expected the $label button');
      expect(
        t.getSize(button).height,
        greaterThanOrEqualTo(48.0),
        reason: '$label is under the WCAG 2.5.5 tap-target floor',
      );
      final pin = find.ancestor(
        of: button,
        matching: find.byWidgetPredicate(
          (w) => w is SizedBox && w.height != null && w.height! >= 48.0,
        ),
      );
      expect(
        pin,
        findsOneWidget,
        reason: '$label is stock — §22.9 requires the height be pinned',
      );
      expect(t.getSize(pin).height, greaterThanOrEqualTo(48.0));
    }

    // Four independent tests (rather than one re-pumping `_app()` four times —
    // the confirmed-fragile pattern above): each state here is its own static
    // override combination, so each gets its own single-mount tree.
    testWidgets('48dp floor — _CredentialUnreachable [Try again], pressed at '
        'a door', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
        source: const _UnreachableSource(),
      ));
      await expectFloor(t, 'Try again');
    });

    testWidgets('48dp floor — _BucketEmpty [Your tickets]', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-gone',
        tickets: [_t(id: 'tk-1', startsAt: _now)],
      ));
      await expectFloor(t, 'Your tickets');
    });

    testWidgets('48dp floor — _BucketError [Try again]', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(ticketId: 'tk-1', tickets: [], readFails: true));
      await expectFloor(t, 'Try again');
    });

    testWidgets('48dp floor — _BucketSignedOut [Sign in]', (t) async {
      _mockChannels();
      await t.pumpWidget(
          _app(ticketId: 'tk-1', tickets: [], signedOut: true));
      await expectFloor(t, 'Sign in');
    });
  });

  group('security surface', () {
    testWidgets('FLAG_SECURE is set on entry and released on exit', (t) async {
      final calls = _mockChannels();

      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
      ));
      await _settle(t);

      expect(
        calls.secure.any(
            (c) => c.method == 'setSecure' && (c.arguments as Map)['secure'] == true),
        isTrue,
        reason: 'a credential surface must block screenshots while shown',
      );

      // Leave the screen — the reference count returns to 0 and the flag clears,
      // so the rest of the app is not left permanently un-screenshottable.
      await t.pumpWidget(const MaterialApp(home: Scaffold()));
      await _settle(t);

      expect(
        calls.secure.any((c) =>
            c.method == 'setSecure' && (c.arguments as Map)['secure'] == false),
        isTrue,
      );
    });

    testWidgets('brightness is driven to max on entry and restored on exit',
        (t) async {
      final calls = _mockChannels();

      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
      ));
      await _settle(t);

      expect(
        calls.bright.any((c) =>
            c.method == 'setMaxBrightness' && (c.arguments as Map)['max'] == true),
        isTrue,
      );

      await t.pumpWidget(const MaterialApp(home: Scaffold()));
      await _settle(t);

      expect(
        calls.bright.any((c) =>
            c.method == 'setMaxBrightness' && (c.arguments as Map)['max'] == false),
        isTrue,
      );
    });

    testWidgets('the brightness ref-count survives a state change WHILE mounted '
        '— a check-in at the gate releases the override exactly once, and '
        'leaving afterwards never releases it twice', (t) async {
      final calls = _mockChannels();
      final live = StateProvider<List<HeldTicket>>(
        (ref) => [_t(isLive: true, startsAt: _now)],
      );

      await t.pumpWidget(_app(ticketId: 'tk-1', tickets: const [], live: live));
      await _settle(t);

      expect(find.byType(BucketQr), findsOneWidget);
      int brightCalls(bool max) => calls.bright
          .where((c) =>
              c.method == 'setMaxBrightness' && (c.arguments as Map)['max'] == max)
          .length;
      expect(brightCalls(true), 1, reason: 'boosted once on the 0→1 edge');
      expect(brightCalls(false), 0);

      // Checked in at the door while the screen is still open: the credential
      // area unmounts, so the override must be released — once.
      ProviderScope.containerOf(
        t.element(find.byType(TicketDetailScreen)),
        listen: false,
      ).read(live.notifier).state = [
        _t(status: 'CHECKED_IN', isLive: true, startsAt: _now)
      ];
      await _settle(t);

      expect(find.text("You're in."), findsOneWidget);
      expect(find.byType(BucketQr), findsNothing);
      expect(brightCalls(false), 1, reason: 'released once on the 1→0 edge');

      // Leaving the screen must not release a second time — an underflow here
      // would drop a parent bright surface in a future stacked-reveal layout.
      await t.pumpWidget(const MaterialApp(home: Scaffold()));
      await _settle(t);
      expect(brightCalls(false), 1);
    });

    testWidgets('FLAG_SECURE engages even in EMPTY — the state can change while '
        'mounted, so protection is not conditional on it; brightness does NOT, '
        'because there is no code to read', (t) async {
      final calls = _mockChannels();

      await t.pumpWidget(_app(ticketId: 'tk-gone', tickets: []));
      await _settle(t);

      expect(calls.secure.isNotEmpty, isTrue);
      // Africa-first battery discipline: BRIGHTNESS_OVERRIDE_FULL is burned only
      // where a camera actually has something to read.
      expect(calls.bright, isEmpty);
    });

    // RF037-D. Mounting `_CredentialArea` was the whole gate on the override,
    // and UPCOMING mounts it too — so a holder opening a ticket for a gathering
    // days away drove a 2GB Android to full brightness for a code nobody is
    // scanning. The boost now follows the door, exactly as the quiet sizing
    // already does.
    testWidgets('UPCOMING shows the quiet code WITHOUT burning the override — '
        'a gathering days away has no camera pointed at it (RF037-D)', (t) async {
      final calls = _mockChannels();

      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_upcomingTicket()],
      ));
      await _settle(t);

      // The code is still there — this is a scoping change, not a hiding one.
      expect(find.byType(BucketQr), findsOneWidget);
      expect(find.text('Not yet — raise this when you arrive.'), findsOneWidget);
      expect(
        calls.bright,
        isEmpty,
        reason: 'UPCOMING must not touch the window brightness attribute at all',
      );
    });

    testWidgets('the boost follows the DOOR, not the mount — READY→UPCOMING→'
        'READY while mounted boosts, restores and re-boosts exactly once per '
        'edge, and leaving never releases twice (RF037-D)', (t) async {
      final calls = _mockChannels();
      final live = StateProvider<List<HeldTicket>>((ref) => [_readyTicket()]);

      await t.pumpWidget(_app(ticketId: 'tk-1', tickets: const [], live: live));
      await _settle(t);

      int brightCalls(bool max) => calls.bright
          .where((c) =>
              c.method == 'setMaxBrightness' && (c.arguments as Map)['max'] == max)
          .length;

      expect(find.byType(BucketQr), findsOneWidget);
      expect(brightCalls(true), 1, reason: 'READY boosted on the 0→1 edge');
      expect(brightCalls(false), 0);

      void setHeld(List<HeldTicket> ts) => ProviderScope.containerOf(
            t.element(find.byType(TicketDetailScreen)),
            listen: false,
          ).read(live.notifier).state = ts;

      // The door shuts again under a screen the holder left open (a re-read on
      // resume lands on a gathering that is no longer LIVE and not yet near).
      setHeld([_upcomingTicket()]);
      await _settle(t);

      expect(find.byType(BucketQr), findsOneWidget,
          reason: 'still UPCOMING, so still a code — only the boost changes');
      expect(brightCalls(true), 1, reason: 'no second boost');
      expect(brightCalls(false), 1, reason: 'released on the READY→UPCOMING edge');

      // Doors open while the holder is standing there.
      setHeld([_readyTicket()]);
      await _settle(t);

      expect(brightCalls(true), 2, reason: 're-boosted once on the way back');
      expect(brightCalls(false), 1);

      // Leaving must release exactly once more — never an underflow that would
      // drop a parent bright surface in a future stacked-reveal layout.
      await t.pumpWidget(const MaterialApp(home: Scaffold()));
      await _settle(t);

      expect(brightCalls(true), 2);
      expect(brightCalls(false), 2);
    });

    // The edge above survives whether the area remounts or not. THIS one pins
    // the harder half: the doors-open boundary crossing under a credential area
    // that never leaves the tree — a screen the holder left open while the
    // parent rebuilds for its own reasons. `initState` cannot see that, so the
    // `quiet` flip has to be handled in place. The counting seam is the proof of
    // "in place": `bucketCredentialProvider` is `autoDispose` and this area is
    // its only listener, so a single fetch across all three states means the
    // area was never rebuilt from scratch.
    testWidgets('the quiet flip is handled WITHOUT a remount — one credential '
        'fetch spans READY→UPCOMING→READY (RF037-D)', (t) async {
      final calls = _mockChannels();
      final source = _CountingSource();
      final live = StateProvider<List<HeldTicket>>((ref) => [_readyTicket()]);

      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: const [],
        live: live,
        source: source,
        synchronousRead: true,
      ));
      await _settle(t);

      int brightCalls(bool max) => calls.bright
          .where((c) =>
              c.method == 'setMaxBrightness' && (c.arguments as Map)['max'] == max)
          .length;

      expect(find.byType(BucketQr), findsOneWidget);
      expect(source.calls, 1);
      expect(brightCalls(true), 1);

      void setHeld(List<HeldTicket> ts) => ProviderScope.containerOf(
            t.element(find.byType(TicketDetailScreen)),
            listen: false,
          ).read(live.notifier).state = ts;

      setHeld([_upcomingTicket()]);
      await _settle(t);

      expect(source.calls, 1, reason: 'the area stayed mounted — no re-fetch');
      expect(brightCalls(true), 1);
      expect(brightCalls(false), 1, reason: 'released in place on the flip');

      setHeld([_readyTicket()]);
      await _settle(t);

      expect(source.calls, 1, reason: 'still the same mounted area');
      expect(brightCalls(true), 2, reason: 're-boosted in place');
      expect(brightCalls(false), 1);
    });

    // The mirror of the scoping change: it is scoped to the CARD STATE, never to
    // whether the credential future resolved. In READY the code may land a frame
    // after the holder reaches the door, so loading and both failure faces stay
    // bright. This is the behaviour RF037-D must NOT have changed.
    for (final (label, source) in const <(String, BucketCredentialSource)>[
      ('loading', _PendingSource()),
      ('permanently unavailable', _UnfulfilledSource()),
      ('unreachable on 3G', _UnreachableSource()),
    ]) {
      testWidgets('READY stays boosted while the credential is $label', (t) async {
        final calls = _mockChannels();

        await t.pumpWidget(_app(
          ticketId: 'tk-1',
          tickets: [_readyTicket()],
          source: source,
        ));
        await _settle(t);

        expect(find.byType(BucketQr), findsNothing, reason: 'no code resolved');
        expect(
          calls.bright.any((c) =>
              c.method == 'setMaxBrightness' &&
              (c.arguments as Map)['max'] == true),
          isTrue,
          reason: 'the holder is at the door; the code may be one frame away',
        );
      });

      testWidgets('UPCOMING stays dark while the credential is $label', (t) async {
        final calls = _mockChannels();

        await t.pumpWidget(_app(
          ticketId: 'tk-1',
          tickets: [_upcomingTicket()],
          source: source,
        ));
        await _settle(t);

        expect(calls.bright, isEmpty);
      });
    }
  });

  group('signed-out holder — never told a paid ticket is not theirs (RF037-A)',
      () {
    testWidgets('a signed-out deep link shows the sign-in state, not EMPTY',
        (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        // The anon gate returns [] for a signed-out caller — the same input
        // that used to resolve, falsely, to "we can't find that ticket".
        ticketId: 'tk-1',
        tickets: const [],
        signedOut: true,
      ));
      await _settle(t);

      // §22.7: an honest state with a real way forward.
      expect(find.text('Sign in to open your bucket.'), findsOneWidget);
      expect(find.text('Sign in'), findsOneWidget);
      // NOT the false EMPTY assertion — we never looked in a bucket.
      expect(find.textContaining("can't find that ticket"), findsNothing);
      expect(find.byType(BucketQr), findsNothing);
    });

    testWidgets('a signed-IN holder with a genuinely-missing ticket still gets '
        'EMPTY — the discriminator cuts both ways', (t) async {
      _mockChannels();
      await t.pumpWidget(_app(
        ticketId: 'tk-gone',
        tickets: [_t(id: 'tk-1', startsAt: _now)], // signed in, routed one absent
      ));
      await _settle(t);

      expect(find.textContaining("can't find that ticket"), findsOneWidget);
      expect(find.text('Sign in to open your bucket.'), findsNothing);
    });
  });

  group('behavioural remediation teeth (RF037-B)', () {
    testWidgets('RF037-6 · a foreground resume re-reads the bucket, picking up a '
        'check-in that arrived while backgrounded', (t) async {
      _mockChannels();
      var backing = <HeldTicket>[_t(isLive: true, startsAt: _now)]; // READY
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: const [],
        readTickets: () => backing, // read, NOT watched
      ));
      await _settle(t);
      expect(find.byType(BucketQr), findsOneWidget);

      // A check-in lands server-side while the app is backgrounded. The provider
      // does not watch it, so the screen must NOT change on its own…
      backing = [_t(status: 'CHECKED_IN', isLive: true, startsAt: _now)];
      await _settle(t);
      expect(find.text("You're in."), findsNothing,
          reason: 'no reactive channel — a re-read is required');

      // …until the app returns to the foreground, when didChangeAppLifecycleState
      // invalidates my_tickets and the new state renders.
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _settle(t);
      expect(find.text("You're in."), findsOneWidget);
      expect(find.byType(BucketQr), findsNothing);
    });

    test('RF037-3 · the shape-failure telemetry carries reason + length and '
        'NEVER the credential string', () {
      // The load-bearing invariant of the telemetry: a credential in a log is a
      // credential in someone's hands, so the payload must reveal only WHY it was
      // refused and HOW LONG it was — never the string itself. Pinned as a pure
      // function so it holds without a live Sentry hub. (That an event actually
      // fires is exercised by the malformed-degradation path above; asserting it
      // needs a real Sentry hub, whose widget-test wiring is unreliable — the
      // credential-never-leaks half is the one that matters, and it is pinned
      // here.)
      const secret = 'ZUKX:leaked-value-that-must-never-reach-a-log-0123456789';
      final hint = bucketShapeFailureHint(secret);
      expect(hint['reason'], 'prefix/length');
      expect(hint['length'], secret.length);
      expect(hint.containsValue(secret), isFalse);
      expect(hint.values.join(' '), isNot(contains(secret)));
    });

    test('RF037-F · the shape gate throws its OWN subtype, which still IS a '
        'BucketCredentialUnavailable', () {
      // BucketCredentialUnavailable's docstring declares itself PERMANENT ONLY
      // and forbids wrapping anything else into it. The shape refusal is
      // genuinely permanent — a string that fails prefix/length can only come
      // from a server bug, a bad deploy or a tampered response — so it belongs
      // UNDER that type, but as a named subtype rather than a wrap of the base,
      // so the rule reads as an absolute and nobody cites this file as the
      // precedent for the next wrap.
      expect(
        () => assertWellFormedBucketCredential('not-a-bucket-credential'),
        throwsA(isA<BucketCredentialMalformed>()),
      );
      // …and the half that keeps every existing dispatch intact: the screen
      // branches on `e is BucketCredentialUnavailable`
      // (ticket_detail_screen.dart) and must keep taking the no-retry honest
      // branch for a malformed string, with zero changes on its side.
      expect(
        () => assertWellFormedBucketCredential('not-a-bucket-credential'),
        throwsA(isA<BucketCredentialUnavailable>()),
      );
      // The three refusable shapes, each landing on the subtype: wrong prefix,
      // prefix-only (nothing after it), and over the painter's ceiling.
      for (final bad in <String>[
        'not-a-bucket-credential',
        kBucketCredentialPrefix,
        '$kBucketCredentialPrefix${'x' * kBucketCredentialMaxLength}',
      ]) {
        expect(
          () => assertWellFormedBucketCredential(bad),
          throwsA(isA<BucketCredentialMalformed>()),
          reason: 'shape refusal must carry the named subtype',
        );
      }
      // A well-formed string is untouched by any of this.
      expect(
        assertWellFormedBucketCredential(
                'ZUKA:BKT:v1:bref-abc:nonce-123:sig-deadbeef')
            .value,
        'ZUKA:BKT:v1:bref-abc:nonce-123:sig-deadbeef',
      );
    });

    testWidgets('RF037-5 · a session change recomputes the credential rather '
        'than serving the prior Person\'s string', (t) async {
      _mockChannels();
      final source = _CountingSource();
      await t.pumpWidget(_app(
        ticketId: 'tk-1',
        tickets: [_t(isLive: true, startsAt: _now)],
        source: source,
      ));
      await _settle(t);
      expect(find.byType(BucketQr), findsOneWidget);
      expect(source.calls, 1, reason: 'fetched once for the first Person');

      // The Person session changes while a listener is still mounted. Because
      // bucketCredentialProvider WATCHES the session, it must recompute and
      // re-fetch — never serve the cached string of the previous identity.
      ProviderScope.containerOf(
        t.element(find.byType(TicketDetailScreen)),
        listen: false,
      ).invalidate(organiserSessionProvider);
      await _settle(t);

      expect(source.calls, 2, reason: 'a session change re-fetched the credential');
    });
  });
}
