/// Formats a duration the way classic players do: `3:07`, `1:02:45`.
String formatClock(Duration duration) {
  final negative = duration.isNegative;
  final d = duration.abs();
  final hours = d.inHours;
  final minutes = d.inMinutes.remainder(60);
  final seconds = d.inSeconds.remainder(60);
  final ss = seconds.toString().padLeft(2, '0');
  final body = hours > 0
      ? '$hours:${minutes.toString().padLeft(2, '0')}:$ss'
      : '$minutes:$ss';
  return negative ? '-$body' : body;
}

/// Remaining time, rendered with a leading minus: `-2:11`.
String formatRemaining(Duration position, Duration total) {
  final remaining = total - position;
  return '-${formatClock(remaining.isNegative ? Duration.zero : remaining)}';
}

String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = value >= 100 || unit == 0 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

String pluralize(int count, String singular, [String? plural]) =>
    '$count ${count == 1 ? singular : (plural ?? '${singular}s')}';
