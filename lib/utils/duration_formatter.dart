/// Shared human-readable duration formatting across timers, drafts,
/// History summary cards, and collation analytics reports.
class DurationFormatter {
  const DurationFormatter._();

  /// Maximum active duration accumulated for an unsubmitted manual draft
  /// when backgrounded/closed without submitting (60-minute session cap).
  static const int maxDraftSessionSeconds = 3600;

  /// Formats [d] cleanly into Days, Hours, Minutes, and Seconds:
  /// - `< 1 hour`:    `"18m 05s"` (or `"18m"` when [includeSeconds] is false)
  /// - `1h..< 24h`:   `"4h 30m 39s"` (or `"4h 30m"`)
  /// - `>= 24h`:      `"1d 0h 24m 00s"` (or `"1d 0h 24m"`)
  static String format(Duration d, {bool includeSeconds = true}) {
    final totalSeconds = d.inSeconds < 0 ? 0 : d.inSeconds;
    final days = totalSeconds ~/ 86400;
    final hours = (totalSeconds % 86400) ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;

    final minStr = (days > 0 || hours > 0)
        ? minutes.toString().padLeft(2, '0')
        : '$minutes';
    final secStr = seconds.toString().padLeft(2, '0');

    if (days > 0) {
      return includeSeconds
          ? '${days}d ${hours}h ${minStr}m ${secStr}s'
          : '${days}d ${hours}h ${minStr}m';
    }
    if (hours > 0) {
      return includeSeconds
          ? '${hours}h ${minStr}m ${secStr}s'
          : '${hours}h ${minStr}m';
    }
    return includeSeconds ? '${minutes}m ${secStr}s' : '${minutes}m';
  }

  static String formatSeconds(
    int totalSeconds, {
    bool includeSeconds = true,
  }) {
    return format(
      Duration(seconds: totalSeconds < 0 ? 0 : totalSeconds),
      includeSeconds: includeSeconds,
    );
  }
}
