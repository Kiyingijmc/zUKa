import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/organiser/poster/poster_media.dart';

/// F024 — the pure poster media helpers: the ≤ 80 KB budget constant (must match
/// the backend invariant), the human byte formatter, and the A-08 before→after
/// data-cost copy ("2.1 MB → 74 KB — loads 28× faster on 3G").
void main() {
  group('kPosterMaxBytes', () {
    test('is exactly the backend ≤80KB hero budget (81920 bytes)', () {
      // The client budget MUST equal attach_gathering_poster's c_max_bytes (S057)
      // — a drift here means the client would ship blobs the server rejects (ZK413)
      // or needlessly refuse ones it would accept.
      expect(kPosterMaxBytes, 81920);
    });
  });

  group('formatPosterBytes', () {
    test('MB above a mebibyte, one decimal', () {
      expect(formatPosterBytes(2202009), '2.1 MB');
    });
    test('KB below a mebibyte, rounded', () {
      expect(formatPosterBytes(75776), '74 KB'); // 75776 / 1024 = 74.0
      expect(formatPosterBytes(81920), '80 KB');
    });
    test('bytes below a kibibyte', () {
      expect(formatPosterBytes(512), '512 B');
    });
  });

  group('posterSpeedupFactor', () {
    test('rounds the ratio and floors at 1', () {
      expect(posterSpeedupFactor(2202009, 75776), 29); // ~29.06
      expect(posterSpeedupFactor(1000, 900), 1); // ~1.1 → floor 1
      expect(posterSpeedupFactor(1000, 0), 1); // guard divide-by-zero
    });
  });

  group('posterCompressionCopy', () {
    test('includes the "loads N× faster" clause when the saving is ≥2×', () {
      final copy = posterCompressionCopy(2202009, 74752);
      expect(copy, contains('→'));
      expect(copy, contains('MB'));
      expect(copy, contains('KB'));
      expect(copy, contains('faster on 3G'));
      expect(copy, matches(RegExp(r'loads \d+× faster')));
    });

    test('omits the faster clause when the saving is <2× (never claims a lie)', () {
      final copy = posterCompressionCopy(80000, 74752); // ~1.07×
      expect(copy, isNot(contains('faster')));
      expect(copy, contains('→'));
    });
  });
}
