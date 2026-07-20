import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';

import 'poster_media.dart';

/// The output format the on-device compressor targets. Deliberately NOT the
/// plugin's `CompressFormat` — keeping it a local enum means the ladder logic
/// ([PosterService.compressToBudget]) is unit-testable with a fake compressor that
/// never touches `flutter_image_compress` (which needs a device/platform channel).
/// We only ever PRODUCE `webp`/`jpeg`; PNG is an accepted INPUT the backend allows
/// but we never emit it (it is the worst ratio for a photo).
enum PosterFormat { webp, jpeg }

extension on PosterFormat {
  String get mime => switch (this) {
        PosterFormat.webp => 'image/webp',
        PosterFormat.jpeg => 'image/jpeg',
      };
  String get ext => switch (this) {
        PosterFormat.webp => 'webp',
        PosterFormat.jpeg => 'jpg',
      };
}

/// Injectable on-device compressor. Signature mirrors the shape
/// [PosterService] needs from `FlutterImageCompress.compressWithFile`, but with
/// OUR [PosterFormat] so tests can drive the budget ladder deterministically.
/// Returns the compressed bytes, or null when the encoder is unavailable
/// (e.g. WebP on API < 28 with no hardware encoder — caveat b).
typedef PosterCompressFn = Future<Uint8List?> Function(
  String path, {
  required int minWidth,
  required int quality,
  required PosterFormat format,
});

/// At-startup lost-pick recovery slot (caveat a). On a 2GB Android the system can
/// kill MainActivity WHILE the gallery/camera is foregrounded; on relaunch the
/// picked file would otherwise be lost. [recoverLostPosterPickAtStartup] (called
/// from `bootstrap`) runs `retrieveLostData()` and parks any recovered image here;
/// the poster editor drains it on open (it is the only surface that knows which
/// gathering the pick was for). A recovered file left undrained is inert — just a
/// path in the temp cache — never auto-attached to the wrong gathering.
final ValueNotifier<XFile?> pendingLostPosterPick = ValueNotifier<XFile?>(null);

/// Best-effort recovery of a poster pick interrupted by an activity kill (caveat
/// a). Android-only and fully swallowed: a recovery failure must NEVER block app
/// startup. Called once from `bootstrap` after Supabase init.
Future<void> recoverLostPosterPickAtStartup() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    final r = await ImagePicker().retrieveLostData();
    if (!r.isEmpty && r.file != null && r.type == RetrieveType.image) {
      pendingLostPosterPick.value = r.file;
    }
  } catch (_) {
    // Recovery is a nicety, not a guarantee — never let it crash the boot path.
  }
}

/// Wraps `image_picker` (pick) and `flutter_image_compress` (compress-to-budget)
/// behind one seam the controller talks to. The picker and the compressor are
/// injectable so the ladder and the WebP→JPEG fallback are proven in plain unit
/// tests, with no device.
class PosterService {
  PosterService({ImagePicker? picker, PosterCompressFn? compress})
      : _picker = picker ?? ImagePicker(),
        _compress = compress ?? _defaultCompress;

  final ImagePicker _picker;
  final PosterCompressFn _compress;

  /// Pick ONE image from [source]. A cancelled or permission-denied pick returns
  /// null cleanly — the caller renders no partial state, no error (cancelling is
  /// not failing). `requestFullMetadata: false` skips the iOS photo-library
  /// metadata prompt we don't need (we re-encode anyway).
  Future<XFile?> pick({required ImageSource source}) =>
      _picker.pickImage(source: source, requestFullMetadata: false);

  /// Compress [file] to the ≤ 80 KB hero budget by walking
  /// [kPosterCompressionLadder] and returning the FIRST rung whose output fits.
  /// Returns null when NOTHING on the ladder fits — the caller must then fail
  /// gracefully (retry a different photo / skip), never upload an over-budget blob
  /// and lean on the backend's `ZK413` (RPC contract §6).
  Future<PosterCompressionResult?> compressToBudget(XFile file) async {
    final originalBytes = await file.length();
    for (final (minWidth, quality) in kPosterCompressionLadder) {
      final out = await _tryRung(file.path, minWidth, quality);
      if (out != null && out.bytes.length <= kPosterMaxBytes) {
        assert(out.bytes.isNotEmpty);
        return PosterCompressionResult(
          bytes: out.bytes,
          mimeType: out.format.mime,
          ext: out.format.ext,
          originalBytes: originalBytes,
        );
      }
    }
    return null;
  }

  /// One ladder rung: WebP first (best ratio). If the WebP encoder is unavailable
  /// or throws (caveat b — HEIC/WebP hardware encoder can be absent below API 28),
  /// fall back to JPEG. A WebP result that merely EXCEEDS the budget is NOT a
  /// fallback trigger — JPEG is larger, so the next (smaller) rung is the answer,
  /// not JPEG at this rung.
  Future<({Uint8List bytes, PosterFormat format})?> _tryRung(
      String path, int minWidth, int quality) async {
    try {
      final w = await _compress(path,
          minWidth: minWidth, quality: quality, format: PosterFormat.webp);
      if (w != null && w.isNotEmpty) {
        return (bytes: w, format: PosterFormat.webp);
      }
    } catch (_) {
      // WebP encoder missing/failed → fall through to the JPEG fallback.
    }
    try {
      final j = await _compress(path,
          minWidth: minWidth, quality: quality, format: PosterFormat.jpeg);
      if (j != null && j.isNotEmpty) {
        return (bytes: j, format: PosterFormat.jpeg);
      }
    } catch (_) {
      // Both encoders unavailable at this rung — treat as "rung produced nothing".
    }
    return null;
  }

  /// Read a recovered lost pick out of [pendingLostPosterPick] (once). Returns the
  /// file if one is waiting for this open, clearing the slot so it is never
  /// re-ingested.
  static XFile? takeLostPick() {
    final f = pendingLostPosterPick.value;
    if (f != null) pendingLostPosterPick.value = null;
    return f;
  }
}

/// The real compressor: `flutter_image_compress`, keeping aspect ratio inside a
/// [minWidth]-square box (the ladder re-checks the resulting BYTES, so exact box
/// semantics don't affect budget correctness — a busy flyer just lands on a lower
/// rung). Returns null when the platform encoder is unavailable.
Future<Uint8List?> _defaultCompress(
  String path, {
  required int minWidth,
  required int quality,
  required PosterFormat format,
}) {
  return FlutterImageCompress.compressWithFile(
    path,
    minWidth: minWidth,
    minHeight: minWidth,
    quality: quality,
    format: switch (format) {
      PosterFormat.webp => CompressFormat.webp,
      PosterFormat.jpeg => CompressFormat.jpeg,
    },
  );
}
