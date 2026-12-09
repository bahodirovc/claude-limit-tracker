import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:intl/intl.dart';
import '../models/claude_usage.dart';

class WidgetSyncService {
  static const String androidWidget3x2Name = 'ClaudeWidgetProvider';
  static const String androidWidget2x2Name = 'ClaudeWidget2x2Provider';
  static const String iOSWidgetName = 'ClaudeLimitWidget';
  static const String appGroupId = 'group.com.example.claudelimittracker';

  static bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static Future<void> initialize() async {
    if (!_isMobile) return;
    await HomeWidget.setAppGroupId(appGroupId);
  }

  static String _formatWidgetCountdown(UsageWindow window) {
    final diff = window.timeUntilReset;
    if (diff == null) return '--';
    if (diff == Duration.zero) return 'now';
    final d = diff.inDays;
    final h = diff.inHours % 24;
    final m = diff.inMinutes % 60;
    if (d > 0) return '${d}d ${h}h';
    if (h > 0) return '${h}h ${m}m';
    return '${m}m';
  }

  static Future<void> saveWidgetAuth({
    required String orgId,
    required String cookies,
  }) async {
    if (!_isMobile) return;
    try {
      await Future.wait([
        HomeWidget.saveWidgetData<String>('org_id', orgId),
        HomeWidget.saveWidgetData<String>('claude_cookies', cookies),
      ]);
    } catch (e) {
      debugPrint('Widget auth save error: $e');
    }
  }

  static Future<void> syncUsageToWidget(ClaudeUsage usage) async {
    if (!_isMobile) return;
    try {
      final timeStr = DateFormat('HH:mm').format(usage.lastUpdated.toLocal());

      await Future.wait([
        HomeWidget.saveWidgetData<int>(
          'five_hour_pct',
          usage.fiveHour.clampedUtilization.round(),
        ),
        HomeWidget.saveWidgetData<String>(
          'five_hour_reset',
          _formatWidgetCountdown(usage.fiveHour),
        ),
        HomeWidget.saveWidgetData<int>(
          'seven_day_pct',
          usage.sevenDay.clampedUtilization.round(),
        ),
        HomeWidget.saveWidgetData<String>(
          'seven_day_reset',
          _formatWidgetCountdown(usage.sevenDay),
        ),
        HomeWidget.saveWidgetData<String>('plan_name', usage.planName),
        HomeWidget.saveWidgetData<String>('last_updated', timeStr),
      ]);

      await Future.wait([
        HomeWidget.updateWidget(
          androidName: androidWidget3x2Name,
          iOSName: iOSWidgetName,
        ),
        HomeWidget.updateWidget(
          androidName: androidWidget2x2Name,
        ),
      ]);
    } catch (e) {
      debugPrint('Widget sync error: $e');
    }
  }
}
