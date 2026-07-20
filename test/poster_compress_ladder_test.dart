import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:zuka/features/organiser/poster/poster_media.dart';
import 'package:zuka/features/organiser/poster/poster_service.dart';

/// F024 — the on-device compression BUDGET LADDER, proven with an injected fake
/// compressor (no device). The teeth here are the ≤ 80 KB FAILURE path: a photo
/// that cannot be compressed under budget must yield null (→ retry/skip in the UI),
/// never a returned over-budget result the caller might upload.
void main() {
  // A picked file whose reported on-disk size is [originalBytes]; the path is
  // ignored by the fake compressor.
  XFile fileOf(int originalBytes) =>
      XFile.fromData(Uint8List(0), length: originalBytes, path: 'x.jpg');

  group('compressToBudget — first rung under budget wins', () {
    test('returns the FIRST ladder rung whose output ≤ 80 KB (WebP)', () async {
      // Fake output size = minWidth * quality (monotonic in both). For the ladder
      // [(1080,82)=88560 over, (1080,68)=73440 UNDER, (960,60)=57600 under, …] the
      // SECOND rung is the first to fit — proving first-fit, not smallest-fit.
      final svc = PosterService(
        compress: (path, {required minWidth, required quality, required format}) async =>
            Uint8List(minWidth * quality),
      );
      final res = await svc.compressToBudget(fileOf(2202009));
      expect(res, isNotNull);
      expect(res!.compressedBytes, 1080 * 68); // 73440 — the second rung
      expect(res.compressedBytes, lessThanOrEqualTo(kPosterMaxBytes));
      expect(res.mimeType, 'image/webp');
      expect(res.ext, 'webp');
      expect(res.originalBytes, 2202009); // carried for the before→after copy
      expect(res.withinBudget, isTrue);
    });
  });

  group('compressToBudget — the ≤80KB FAILURE path (mutation teeth)', () {
    test('an input that never fits the budget yields null, never a blob', () async {
      // Every rung is far over budget → the ladder exhausts and returns null. If
      // the budget check were dropped (or `<=` flipped to `>=`), this returns a
      // 200 KB result and the test goes red.
      var calls = 0;
      final svc = PosterService(
        compress: (path, {required minWidth, required quality, required format}) async {
          calls++;
          return Uint8List(200000);
        },
      );
      final res = await svc.compressToBudget(fileOf(5000000));
      expect(res, isNull);
      // Walked the whole ladder (WebP each rung; JPEG only fires on a WebP THROW,
      // not on over-budget, so exactly one call per rung here).
      expect(calls, kPosterCompressionLadder.length);
    });
  });

  group('compressToBudget — WebP→JPEG fallback (caveat b)', () {
    test('falls back to JPEG when the WebP encoder throws', () async {
      final svc = PosterService(
        compress: (path, {required minWidth, required quality, required format}) async {
          if (format == PosterFormat.webp) {
            throw StateError('no webp encoder below API 28');
          }
          return Uint8List(50000); // JPEG fits at the first rung
        },
      );
      final res = await svc.compressToBudget(fileOf(3000000));
      expect(res, isNotNull);
      expect(res!.mimeType, 'image/jpeg');
      expect(res.ext, 'jpg');
      expect(res.compressedBytes, 50000);
    });

    test('a WebP result merely OVER budget does NOT trigger the JPEG fallback',
        () async {
      // WebP succeeds (non-empty) but is over budget at the early rungs; JPEG must
      // NOT be consulted at those rungs (it is only for a missing encoder). The
      // answer is a LOWER rung's WebP, not JPEG.
      final formats = <PosterFormat>[];
      final svc = PosterService(
        compress: (path, {required minWidth, required quality, required format}) async {
          formats.add(format);
          return Uint8List(minWidth * quality); // always WebP-shaped, monotonic
        },
      );
      final res = await svc.compressToBudget(fileOf(2202009));
      expect(res!.mimeType, 'image/webp');
      // Only WebP was ever asked for — JPEG never entered the picture.
      expect(formats, everyElement(PosterFormat.webp));
    });
  });
}
