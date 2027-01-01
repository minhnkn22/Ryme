import '../ui2/activity/catalogue.dart' show activityLibrary, activityByName;

int? strengthDuration(List? sessions, int start, int end) {
  if (sessions == null) return null;
  final strength = activityLibrary
      .firstWhere((g) => g.name == 'Strength')
      .items;
  final spans = <(int, int)>[];
  for (final item in sessions.whereType<Map>()) {
    if (!strength.contains(activityByName(item['type'] as String?))) continue;
    final a = item['start_ts'], b = item['end_ts'];
    if (a is! int || b is! int || b <= a) return null;
    if (b > start && a < end) {
      spans.add((a.clamp(start, end), b.clamp(start, end)));
    }
  }
  if (spans.isEmpty) return null;
  spans.sort((a, b) => a.$1.compareTo(b.$1));
  int total = 0, cursor = start;
  for (final (a, b) in spans) {
    if (b <= cursor) continue;
    total += b - (a > cursor ? a : cursor);
    cursor = b;
  }
  return (total / 60).round();
}
