import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';
import 'claude_api_service.dart';
import 'widget_sync_service.dart';

const String refreshTaskName = 'claude_limit_periodic_refresh';
const String cachedUsagePrefKey = 'cached_claude_usage';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task == refreshTaskName) {
      try {
        await WidgetSyncService.initialize();
        final api = ClaudeApiService();
        final usage = await api.fetchUsage();

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(cachedUsagePrefKey, usage.toStorageString());
        await WidgetSyncService.syncUsageToWidget(usage);
      } catch (_) {
        // Keep last cached widget state if background network fails.
      }
    }
    return Future.value(true);
  });
}

class BackgroundRefreshService {
  static Future<void> initializeAndSchedule() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    await Workmanager().initialize(callbackDispatcher, isInDebugMode: false);
    await Workmanager().registerPeriodicTask(
      refreshTaskName,
      refreshTaskName,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  }
}
