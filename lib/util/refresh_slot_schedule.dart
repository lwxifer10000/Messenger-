import 'js_compat.dart' as js;

const slotMs = 15000;
const windowMs = 3 * 3600 * 1000;
const staleMs = 20 * 3600 * 1000;
const _slots = windowMs ~/ slotMs;

int? _parseHex(String s) {
  final m = RegExp(
    r'^[\t\n\v\f\r    ﻿]*([+-]?)(?:0[xX])?([0-9a-fA-F]+)',
  ).firstMatch(s);
  if (m == null) return null;
  final v = int.parse(m.group(2)!, radix: 16);
  return m.group(1) == '-' ? -v : v;
}

int? slotOf(Object? tag) {
  final n = _parseHex(js.cut('$tag', 0, 8));
  return n == null ? null : n % _slots;
}

int windowStart(int at) {
  final d = DateTime.fromMillisecondsSinceEpoch(at);
  return DateTime(d.year, d.month, d.day, 2).millisecondsSinceEpoch;
}

bool isDue(Object? tag, num last, [int? at]) {
  final t = at ?? js.now();
  final slot = slotOf(tag);
  if (slot == null) return false;
  final start = windowStart(t);
  return t >= start + slot * slotMs &&
      t < start + windowMs &&
      t - last > staleMs;
}

/// Recheck the local clock at least hourly to accommodate time zone changes.
Duration nextRefreshCheck(Object? tag, num last, int now) {
  final start = windowStart(now);
  final slot = slotOf(tag);
  final end = start + windowMs;
  final date = DateTime.fromMillisecondsSinceEpoch(now);
  final tomorrow = DateTime(date.year, date.month, date.day + 1, 2);
  var next = tomorrow.millisecondsSinceEpoch;
  if (now < start) {
    next = start;
  } else if (now < end) {
    if (slot == null) return const Duration(minutes: 1);
    final assigned = start + slot * slotMs;
    final stale = (last + staleMs).floor() + 1;
    final due = assigned > stale ? assigned : stale;
    if (now >= due) return const Duration(milliseconds: slotMs);
    if (due < end) next = due;
  }
  return Duration(milliseconds: (next - now).clamp(1, 3600000));
}
