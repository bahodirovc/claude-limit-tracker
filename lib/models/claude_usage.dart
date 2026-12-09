import 'dart:convert';

class UsageWindow {
  final double utilization; // 0.0 to 100.0
  final DateTime? resetsAt;

  const UsageWindow({
    required this.utilization,
    this.resetsAt,
  });

  double get clampedUtilization => utilization.clamp(0.0, 100.0);
  double get remainingPercent => (100.0 - clampedUtilization).clamp(0.0, 100.0);

  Duration? get timeUntilReset {
    if (resetsAt == null) return null;
    final diff = resetsAt!.difference(DateTime.now().toUtc());
    return diff.isNegative ? Duration.zero : diff;
  }

  String get formattedResetCountdown {
    final diff = timeUntilReset;
    if (diff == null) return '--';
    if (diff == Duration.zero) return 'Hozir yangilanadi';

    final days = diff.inDays;
    final hours = diff.inHours % 24;
    final minutes = diff.inMinutes % 60;

    if (days > 0) {
      return '${days}k ${hours}s';
    }
    if (hours > 0) {
      return '${hours}s ${minutes}d';
    }
    return '$minutes daq';
  }

  factory UsageWindow.fromJson(Map<String, dynamic> json) {
    final rawUtil = json['utilization'];
    final util = rawUtil is num ? rawUtil.toDouble() : 0.0;
    final resetsRaw = json['resets_at'] as String?;
    return UsageWindow(
      utilization: util,
      resetsAt: resetsRaw != null ? DateTime.tryParse(resetsRaw)?.toUtc() : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'utilization': utilization,
        'resets_at': resetsAt?.toIso8601String(),
      };
}

class ClaudeUsage {
  final UsageWindow fiveHour;
  final UsageWindow sevenDay;
  final UsageWindow? sevenDayOpus;
  final String planName;
  final DateTime lastUpdated;
  final bool isDemo;

  const ClaudeUsage({
    required this.fiveHour,
    required this.sevenDay,
    this.sevenDayOpus,
    required this.planName,
    required this.lastUpdated,
    this.isDemo = false,
  });

  factory ClaudeUsage.demo() {
    final now = DateTime.now().toUtc();
    return ClaudeUsage(
      fiveHour: UsageWindow(
        utilization: 42.0,
        resetsAt: now.add(const Duration(hours: 2, minutes: 38)),
      ),
      sevenDay: UsageWindow(
        utilization: 27.0,
        resetsAt: now.add(const Duration(days: 4, hours: 11)),
      ),
      sevenDayOpus: UsageWindow(
        utilization: 15.0,
        resetsAt: now.add(const Duration(days: 4, hours: 11)),
      ),
      planName: 'Claude Pro (Demo)',
      lastUpdated: now,
      isDemo: true,
    );
  }

  factory ClaudeUsage.fromApiJson(
    Map<String, dynamic> json, {
    String planName = 'Claude Pro',
  }) {
    final fiveHourMap = json['five_hour'] as Map<String, dynamic>?;
    final sevenDayMap = json['seven_day'] as Map<String, dynamic>?;
    final opusMap = json['seven_day_opus'] as Map<String, dynamic>?;

    return ClaudeUsage(
      fiveHour: fiveHourMap != null
          ? UsageWindow.fromJson(fiveHourMap)
          : const UsageWindow(utilization: 0),
      sevenDay: sevenDayMap != null
          ? UsageWindow.fromJson(sevenDayMap)
          : const UsageWindow(utilization: 0),
      sevenDayOpus: opusMap != null ? UsageWindow.fromJson(opusMap) : null,
      planName: planName,
      lastUpdated: DateTime.now().toUtc(),
      isDemo: false,
    );
  }

  factory ClaudeUsage.fromStorageString(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return ClaudeUsage(
      fiveHour: UsageWindow.fromJson(map['five_hour'] as Map<String, dynamic>),
      sevenDay: UsageWindow.fromJson(map['seven_day'] as Map<String, dynamic>),
      sevenDayOpus: map['seven_day_opus'] != null
          ? UsageWindow.fromJson(map['seven_day_opus'] as Map<String, dynamic>)
          : null,
      planName: (map['plan_name'] as String?) ?? 'Claude Pro',
      lastUpdated: DateTime.parse(map['last_updated'] as String).toUtc(),
      isDemo: (map['is_demo'] as bool?) ?? false,
    );
  }

  String toStorageString() => jsonEncode({
        'five_hour': fiveHour.toJson(),
        'seven_day': sevenDay.toJson(),
        'seven_day_opus': sevenDayOpus?.toJson(),
        'plan_name': planName,
        'last_updated': lastUpdated.toIso8601String(),
        'is_demo': isDemo,
      });
}
