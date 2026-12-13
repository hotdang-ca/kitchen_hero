/// Formats a UTC timestamp as `HH:MM UTC` for Checklist Run due windows,
/// attribution captions, and Item Audit Log entries.
String formatUtcClock(DateTime utc) {
  final t = utc.toUtc();
  final hh = t.hour.toString().padLeft(2, '0');
  final mm = t.minute.toString().padLeft(2, '0');
  return '$hh:$mm UTC';
}
