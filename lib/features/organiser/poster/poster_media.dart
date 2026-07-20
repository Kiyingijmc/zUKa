import 'package:flutter/foundation.dart';

/// The ≤ 80 KB (81920-byte) PRODUCT hero budget for a gathering poster. This is
/// the SAME number the backend enforces as a hard invariant in
/// `attach_gathering_poster` (`ZK413` over budget — see S057
/// `20260718120001_fn_attach_gathering_poster.sql`). The client compresses UNDER
/// this budget before uploading, so the server's `ZK413` is a backstop/race guard,
/// never the primary UX (RPC contract §6: "≤ 80 KB is the client's job").
const int kPosterMaxBytes = 81920;

/// The bucket's hard STORAGE backstop (96 KiB, `file_size_limit` in the S057
/// bucket migration). Mirrored here only so the client never even attempts an
/// upload the Storage layer would reject outright — the product budget above is
/// the real target and is always the smaller of the two.
const int kPosterBucketMaxBytes = 98304;

/// The compression ladder: descending (targetWidth, quality) rungs the compressor
/// walks, taking the FIRST result that lands ≤ [kPosterMaxBytes]. A poster is a
/// 4:5 hero, so widths start at 1080 (the Detail hero's logical width on a dense
/// 2GB-Android screen) and step down. Quality drops before size so text on a flyer
/// stays legible as long as possible; only when quality alone can't hit the budget
/// do we shrink pixels. If NOTHING on the ladder fits, the photo is refused
/// (routes to retry/skip — never a silent over-budget upload).
///
/// The exact rungs are a tuning choice, not a contract; the invariant the tests
/// pin is "first rung ≤ budget wins, and an all-over-budget input yields null".
const List<(int minWidth, int quality)> kPosterCompressionLadder = [
  (1080, 82),
  (1080, 68),
  (960, 60),
  (820, 52),
  (720, 46),
  (600, 40),
];

/// A compressed poster ready to upload: the bytes, the real image [mimeType]
/// (`image/webp` or `image/jpeg` — the allowed set the backend accepts, minus PNG
/// which we never PRODUCE), the file [ext], and the ORIGINAL on-disk size so the UI
/// can show the honest before→after data-cost line (A-08).
@immutable
class PosterCompressionResult {
  const PosterCompressionResult({
    required this.bytes,
    required this.mimeType,
    required this.ext,
    required this.originalBytes,
  });

  final Uint8List bytes;
  final String mimeType;
  final String ext;

  /// The picked file's size on disk BEFORE compression (for the before→after copy).
  final int originalBytes;

  int get compressedBytes => bytes.length;

  /// True iff the compressed result is within the product budget. The compressor
  /// only ever returns a result that satisfies this — it is asserted, not hoped.
  bool get withinBudget => compressedBytes <= kPosterMaxBytes;
}

/// Human byte size: "2.1 MB" above a mebibyte, "74 KB" below. Deliberately terse
/// (Africa-first: the number IS the message — data costs money).
String formatPosterBytes(int bytes) {
  if (bytes >= 1048576) {
    return '${(bytes / 1048576).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).round()} KB';
  }
  return '$bytes B';
}

/// How many times smaller the compressed poster is than the original, floored at
/// 1. Used only for the "loads N× faster on 3G" honesty clause, and only shown
/// when it is a real saving (≥ 2×).
int posterSpeedupFactor(int originalBytes, int compressedBytes) {
  if (compressedBytes <= 0) return 1;
  final f = (originalBytes / compressedBytes).round();
  return f < 1 ? 1 : f;
}

/// The A-08 before→after data-cost line: "2.1 MB → 74 KB — loads 28× faster on
/// 3G". The "loads N× faster" clause is appended only when the saving is ≥ 2×
/// (below that it would be noise, and 1× would be a lie).
String posterCompressionCopy(int originalBytes, int compressedBytes) {
  final head =
      '${formatPosterBytes(originalBytes)} → ${formatPosterBytes(compressedBytes)}';
  final factor = posterSpeedupFactor(originalBytes, compressedBytes);
  if (factor >= 2) {
    return '$head — loads $factor× faster on 3G';
  }
  return head;
}
