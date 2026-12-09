import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class NotificationService {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static VoidCallback? _onApprovalTap;

  static Future<void> initialize({VoidCallback? onApprovalTap}) async {
    _onApprovalTap = onApprovalTap;
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    if (_initialized) return;

    try {
      const androidSettings =
          AndroidInitializationSettings('@mipmap/ic_launcher');
      const iosSettings = DarwinInitializationSettings();
      const settings = InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      );

      await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: (details) {
          _onApprovalTap?.call();
        },
      );

      final androidImpl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await androidImpl?.requestNotificationsPermission();

      _initialized = true;
    } catch (e) {
      debugPrint('NotificationService init skipped: $e');
    }
  }

  static void setOnApprovalTap(VoidCallback callback) {
    _onApprovalTap = callback;
  }

  static Future<void> showApprovalAlert({
    required String id,
    required String toolName,
    required String summary,
  }) async {
    if (!_initialized) return;
    try {
      const androidDetails = AndroidNotificationDetails(
        'claude_approvals',
        'Claude Code Approvals',
        channelDescription: 'Kompyuterdagi Claude Code ruxsat so\'rovlari',
        importance: Importance.max,
        priority: Priority.high,
        enableVibration: true,
        playSound: true,
      );
      const details = NotificationDetails(android: androidDetails);

      await _plugin.show(
        id.hashCode & 0x7FFFFFFF,
        'Claude ruxsat so\'ramoqda: $toolName',
        summary,
        details,
        payload: id,
      );
    } catch (e) {
      debugPrint('Notification show error: $e');
    }
  }
}
