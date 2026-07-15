import '../models.dart';

/// Human time for a feed card — no `intl` dependency (not in the authorised
/// set). Present-tense, specific, local ("names real numbers"). Live items say
/// "Now"; the StatusPill already carries the LIVE colour.
String feedTimeLabel(FeedItem item, {DateTime? now}) {
  if (item.isLive) return 'Now';
  final start = item.startsAt?.toLocal();
  if (start == null) return '';
  final ref = now ?? DateTime.now();
  final delta = start.difference(ref);

  if (!delta.isNegative && delta.inMinutes < 60) {
    final m = delta.inMinutes;
    return m <= 1 ? 'in 1 min' : 'in $m min';
  }

  final t = _clock(start);
  final startDay = DateTime(start.year, start.month, start.day);
  final today = DateTime(ref.year, ref.month, ref.day);
  final days = startDay.difference(today).inDays;

  if (days == 0) return t; // later today
  if (days == 1) return 'Tomorrow $t';
  return '${_month(start.month)} ${start.day}, $t';
}

/// Absolute date-time range for the gathering-detail screen (F007) — an
/// EXTENSION of this same discovery time helper (reusing its [_clock]/[_month]
/// primitives), not a third hand-rolled formatter. Feed cards want a relative
/// "in 5 min"; a detail page wants the concrete "when", so this is the absolute
/// counterpart living beside [feedTimeLabel].
///
///   same day:   "Jul 16, 8:00 PM – 11:30 PM"
///   crosses day:"Jul 16, 10:00 PM – Jul 17, 3:00 AM"  (Kampala nights run late)
///   no end:     "Jul 16, 8:00 PM"
///   no start:   "" (caller omits the row)
String gatheringWhenLabel(DateTime? startsAt, DateTime? endsAt) {
  if (startsAt == null) return '';
  final s = startsAt.toLocal();
  final startStr = '${_month(s.month)} ${s.day}, ${_clock(s)}';
  if (endsAt == null) return startStr;
  final e = endsAt.toLocal();
  final sameDay = s.year == e.year && s.month == e.month && s.day == e.day;
  final endStr = sameDay ? _clock(e) : '${_month(e.month)} ${e.day}, ${_clock(e)}';
  return '$startStr – $endStr';
}

String _clock(DateTime d) {
  final h24 = d.hour;
  final ampm = h24 < 12 ? 'AM' : 'PM';
  var h = h24 % 12;
  if (h == 0) h = 12;
  final mm = d.minute.toString().padLeft(2, '0');
  return '$h:$mm $ampm';
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
String _month(int m) => _months[(m - 1).clamp(0, 11)];

/// UGX price, integer minor units → "UGX 20,000" or "Free".
String priceLabel(FeedItem item) {
  if (item.isFree) return 'Free';
  final ugx = item.minPriceUgx!;
  final s = ugx.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return 'UGX $buf';
}
