import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/templates/deep_link.dart';

void main() {
  const id = 'ZKA_GATH_abc-123';

  test('zukaGatheringUrl builds the https universal-link magnet (any camera)', () {
    expect(zukaGatheringUrl(id), 'https://zukaapp.com/g/$id');
  });

  test('zukaGatheringScheme builds the zuka:// app link (already routed)', () {
    expect(zukaGatheringScheme(id), 'zuka://g/$id');
  });

  test('the https magnet is the SCAN payload (funnels a no-app scanner to the web/store)', () {
    // The QR encodes the https link, never the raw zuka:// scheme, so a plain camera
    // (no ZUKA) still resolves it. This is the growth-loop contract.
    expect(zukaGatheringUrl(id).startsWith('https://'), isTrue);
    expect(zukaGatheringUrl(id).contains('zuka://'), isFalse);
  });

  test('an empty id is rejected (never emit a dangling link)', () {
    expect(() => zukaGatheringUrl('   '), throwsA(isA<ArgumentError>()));
    expect(() => zukaGatheringScheme(''), throwsA(isA<ArgumentError>()));
  });

  test('the web base is a single source of truth', () {
    expect(zukaGatheringUrl(id).startsWith(kZukaWebBase), isTrue);
  });
}
