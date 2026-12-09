import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/dashboard_screen.dart';
import 'services/background_refresh.dart';
import 'services/notification_service.dart';
import 'services/widget_sync_service.dart';
import 'widgets/claude_ring.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: AppColors.bgNav,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  try {
    await WidgetSyncService.initialize();
  } catch (e) {
    debugPrint('WidgetSyncService init error: $e');
  }
  try {
    await BackgroundRefreshService.initializeAndSchedule();
  } catch (e) {
    debugPrint('BackgroundRefreshService init error: $e');
  }
  try {
    await NotificationService.initialize();
  } catch (e) {
    debugPrint('NotificationService init error: $e');
  }
  runApp(const ClaudeLimitApp());
}

class ClaudeLimitApp extends StatelessWidget {
  const ClaudeLimitApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Claude',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: AppColors.bgDark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.coral,
          brightness: Brightness.dark,
          surface: AppColors.cardSurface,
        ),
      ),
      home: const DashboardScreen(),
    );
  }
}
