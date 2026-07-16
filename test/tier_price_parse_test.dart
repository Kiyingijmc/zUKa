import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/core/widgets/price_text.dart';
import 'package:zuka/features/organiser/models.dart';

/// F006 money-integrity teeth. `price_ugx` is BIGINT integer UGX (SOUL.md) and
/// [parseIntField] is the ONE parser on the money path (price AND capacity). A
/// regression that reintroduces float/double math, or accepts a decimal /
/// negative / separator, must make this suite RED.
///
/// The mutation proof (DoD): swap [parseIntField]'s body for
/// `double.tryParse(s)?.toInt()` and `the 2^53+1 integer round-trips exactly`
/// goes red — a double cannot represent 9007199254740993, it becomes
/// …992 — with no source-grep hack. Restore → green.
void main() {
  group('parseIntField — accepts only clean non-negative integers', () {
    test('plain integers parse to themselves', () {
      expect(parseIntField('0'), 0);
      expect(parseIntField('5000'), 5000);
      expect(parseIntField('25000'), 25000);
    });

    test('surrounding whitespace is trimmed', () {
      expect(parseIntField('  5000 '), 5000);
    });

    test('rejects decimals', () {
      expect(parseIntField('50.0'), isNull);
      expect(parseIntField('5000.'), isNull);
      expect(parseIntField('0.5'), isNull);
    });

    test('rejects thousands separators', () {
      expect(parseIntField('25,000'), isNull);
      expect(parseIntField('25 000'), isNull);
    });

    test('rejects negatives', () {
      expect(parseIntField('-1'), isNull);
      expect(parseIntField('-5000'), isNull);
    });

    test('rejects exponents, signs and stray characters', () {
      expect(parseIntField('1e3'), isNull);
      expect(parseIntField('+5000'), isNull);
      expect(parseIntField('5000x'), isNull);
      expect(parseIntField('UGX 5000'), isNull);
    });

    test('rejects empty / blank', () {
      expect(parseIntField(''), isNull);
      expect(parseIntField('   '), isNull);
    });

    test('rejects leading zeros (lossy round-trip)', () {
      expect(parseIntField('007'), isNull);
      expect(parseIntField('0500'), isNull);
    });

    // ── THE TEETH ──────────────────────────────────────────────────────────
    // 2^53 + 1 is the smallest positive integer a IEEE-754 double CANNOT
    // represent (it rounds to 2^53). A correct int64 parser returns it exactly;
    // any `double`-based reimplementation returns 9007199254740992 and this
    // fails. This is the money-mangling bug caught structurally, not by grep.
    test('a value beyond double precision (2^53+1) round-trips EXACTLY', () {
      const beyondDouble = '9007199254740993'; // 2^53 + 1
      final parsed = parseIntField(beyondDouble);
      expect(parsed, 9007199254740993);
      expect(parsed.toString(), beyondDouble,
          reason: 'a double-based parse would mangle this to …992');
    });
  });

  group('TierEntry.validated — the fields create_tier does NOT check', () {
    TierEntry row({String name = 'VIP', String price = '5000', String cap = ''}) =>
        TierEntry(
            key: 1,
            clientKey: 'test-client-key-1',
            name: name,
            priceText: price,
            capacityText: cap);

    test('a clean priced tier validates', () {
      final v = row().validated();
      expect(v.hasFieldErrors, isFalse);
      expect(v.priceUgx, 5000);
      expect(v.capacity, isNull); // blank = unlimited
    });

    test('empty name is rejected (schema has no non-empty check)', () {
      expect(row(name: '  ').validated().nameError, isNotNull);
    });

    test('over-long name is rejected (schema has no length cap)', () {
      final long = 'x' * (kMaxTierNameLength + 1);
      expect(row(name: long).validated().nameError, isNotNull);
    });

    test('a decimal price is rejected at the client (23514 is only a backstop)',
        () {
      expect(row(price: '50.0').validated().priceError, isNotNull);
    });

    test('empty price is rejected (must type 0 for free)', () {
      expect(row(price: '  ').validated().priceError, isNotNull);
    });

    test('capacity 0 is rejected — a tier sold out from birth', () {
      expect(row(cap: '0').validated().capacityError, isNotNull);
    });

    test('blank capacity is fine — unlimited', () {
      expect(row(cap: '').validated().capacityError, isNull);
    });

    test('a non-numeric capacity is rejected (same integer path as price)', () {
      expect(row(cap: '1.5').validated().capacityError, isNotNull);
      expect(row(cap: '-3').validated().capacityError, isNotNull);
    });

    test('the default free tier is valid and derives ticket_type=standard', () {
      const t = TierEntry.defaultFree(key: 9, clientKey: 'test-client-key-9');
      final v = t.validated();
      expect(v.hasFieldErrors, isFalse);
      expect(v.priceUgx, 0);
      expect(v.capacity, isNull);
      // 'General entry' is NOT one of the seven magic names, so lower() of it
      // falls through to 'standard' server-side — the intended safe class.
      expect(kMagicTierNames.contains(kDefaultTierName.toLowerCase()), isFalse);
    });
  });

  group('groupThousands — hand-rolled, no intl dependency', () {
    test('groups by thousands', () {
      expect(groupThousands(100), '100');
      expect(groupThousands(5000), '5,000');
      expect(groupThousands(25000), '25,000');
      expect(groupThousands(1000000), '1,000,000');
    });

    test('zero and small values', () {
      expect(groupThousands(0), '0');
      expect(groupThousands(7), '7');
    });
  });
}
