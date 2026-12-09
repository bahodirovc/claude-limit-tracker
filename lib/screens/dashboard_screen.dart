import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../models/claude_usage.dart';
import '../services/background_refresh.dart';
import '../services/claude_api_service.dart';
import '../services/notification_service.dart';
import '../services/widget_sync_service.dart';
import '../widgets/claude_ring.dart';
import 'approvals_tab.dart';
import 'connect_claude_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with WidgetsBindingObserver {
  final _api = ClaudeApiService();
  ClaudeUsage _usage = ClaudeUsage.demo();
  bool _loading = false;
  String? _errorMessage;
  Timer? _countdownTimer;

  // 0 = Weekly, 1 = 5 Hours
  int _selectedWindowIndex = 0;
  // 0 = Home, 1 = Stats, 2 = Approvals, 3 = Settings
  int _navIndex = 0;
  int _pendingApprovalsCount = 0;

  static const _nativeChannel = MethodChannel('claude_limit_tracker/cookies');

  WebViewController? _silentWebController;
  bool _silentWebLoaded = false;
  bool _pendingSilentFetch = false;
  Completer<ClaudeUsage>? _silentSyncCompleter;
  Future<void>? _activeRefreshFuture;

  static const _silentSyncJs = '''
    (async () => {
      try {
        const orgRes = await fetch('https://claude.ai/api/organizations', { credentials: 'include' });
        if (!orgRes.ok) {
          SilentClaudeSync.postMessage(JSON.stringify({ error: 'HTTP ' + orgRes.status }));
          return;
        }
        const orgs = await orgRes.json();
        if (!Array.isArray(orgs) || orgs.length === 0) {
          SilentClaudeSync.postMessage(JSON.stringify({ error: 'No organization found' }));
          return;
        }
        const org = orgs[0];
        const usageRes = await fetch('https://claude.ai/api/organizations/' + org.uuid + '/usage', { credentials: 'include' });
        if (!usageRes.ok) {
          SilentClaudeSync.postMessage(JSON.stringify({ error: 'Usage HTTP ' + usageRes.status }));
          return;
        }
        const usage = await usageRes.json();
        SilentClaudeSync.postMessage(JSON.stringify({
          orgId: org.uuid,
          capabilities: org.capabilities || [],
          usage: usage
        }));
      } catch (e) {
        SilentClaudeSync.postMessage(JSON.stringify({ error: String(e) }));
      }
    })();
  ''';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _nativeChannel.setMethodCallHandler((call) async {
      if (call.method == 'triggerRefresh') {
        _refreshUsage(showFeedback: true);
      }
    });
    NotificationService.setOnApprovalTap(() {
      if (mounted) {
        setState(() => _navIndex = 2);
      }
    });
    _initSilentWebView();
    _loadInitial();
    _countdownTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _initSilentWebView() {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    try {
      _silentWebController = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..addJavaScriptChannel(
          'SilentClaudeSync',
          onMessageReceived: (JavaScriptMessage msg) {
            _handleSilentSyncMessage(msg.message);
          },
        )
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageFinished: (String url) async {
              if (url.startsWith('https://claude.ai') &&
                  !url.contains('/login')) {
                _silentWebLoaded = true;
                if (_pendingSilentFetch) {
                  _pendingSilentFetch = false;
                  await Future<void>.delayed(const Duration(milliseconds: 500));
                  await _silentWebController?.runJavaScript(_silentSyncJs);
                }
              }
            },
          ),
        )
        ..setUserAgent(
          defaultTargetPlatform == TargetPlatform.iOS
              ? 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1'
              : 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
        )
        ..loadRequest(Uri.parse('https://claude.ai/new'));
    } catch (e) {
      debugPrint('Silent WebView init skipped: $e');
      _silentWebController = null;
    }
  }

  void _handleSilentSyncMessage(String raw) {
    final completer = _silentSyncCompleter;
    if (completer == null || completer.isCompleted) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        completer.completeError('Invalid response');
        return;
      }
      if (decoded.containsKey('error')) {
        completer.completeError(decoded['error'].toString());
        return;
      }
      final capabilities =
          (decoded['capabilities'] as List?)?.map((e) => e.toString()).toList() ?? [];
      final planName = capabilities.contains('claude_max')
          ? 'Claude Max'
          : capabilities.contains('pro')
              ? 'Claude Pro'
              : 'Claude';
      final usageRaw = decoded['usage'];
      final usageMap = usageRaw is Map<String, dynamic>
          ? usageRaw
          : <String, dynamic>{};
      completer.complete(ClaudeUsage.fromApiJson(usageMap, planName: planName));
    } catch (e) {
      completer.completeError(e);
    }
  }

  Future<ClaudeUsage> _fetchViaSilentWebView({bool forceReload = false}) async {
    final controller = _silentWebController;
    if (controller == null) {
      throw const ClaudeAuthException('Hisobga ulaning (Settings → Login).');
    }
    final completer = Completer<ClaudeUsage>();
    _silentSyncCompleter = completer;

    if (_silentWebLoaded && !forceReload) {
      await controller.runJavaScript(_silentSyncJs);
    } else {
      _silentWebLoaded = false;
      _pendingSilentFetch = true;
      await controller.loadRequest(Uri.parse('https://claude.ai/new'));
    }

    return completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () {
        _pendingSilentFetch = false;
        throw Exception('Yangilash vaqti tugadi. Qaytadan urinib ko\'ring.');
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdownTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_usage.isDemo) {
      _refreshUsage();
    }
  }

  Future<void> _loadInitial() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(cachedUsagePrefKey);
    bool wasConnected = false;
    if (cached != null) {
      try {
        final parsed = ClaudeUsage.fromStorageString(cached);
        wasConnected = !parsed.isDemo;
        if (mounted) setState(() => _usage = parsed);
      } catch (_) {}
    }

    final hasCreds = await _api.hasAnyCredentials();
    if (hasCreds || wasConnected) {
      await _refreshUsage();
    } else {
      await WidgetSyncService.syncUsageToWidget(_usage);
    }
  }

  Future<void> _refreshUsage({bool showFeedback = false}) {
    if (_activeRefreshFuture != null) {
      return _activeRefreshFuture!;
    }
    final future = _doRefreshUsage(showFeedback: showFeedback);
    _activeRefreshFuture = future;
    future.whenComplete(() {
      if (_activeRefreshFuture == future) {
        _activeRefreshFuture = null;
      }
    });
    return future;
  }

  Future<void> _doRefreshUsage({bool showFeedback = false}) async {
    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    try {
      ClaudeUsage fresh;
      if (_silentWebController != null) {
        try {
          fresh = await _fetchViaSilentWebView();
        } catch (_) {
          // Reload claude.ai/new once to refresh session/Cloudflare cookies
          try {
            fresh = await _fetchViaSilentWebView(forceReload: true);
          } catch (_) {
            fresh = await _api.fetchUsage();
          }
        }
      } else {
        fresh = await _api.fetchUsage();
      }

      // Keep widget auth cookies & orgId fresh for direct widget refresh button
      final liveCookies = await _api.getNativeWebViewCookies();
      final orgId = await _api.getOrgId();
      if (liveCookies != null &&
          liveCookies.isNotEmpty &&
          orgId != null &&
          orgId.isNotEmpty) {
        await WidgetSyncService.saveWidgetAuth(
          orgId: orgId,
          cookies: liveCookies,
        );
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cachedUsagePrefKey, fresh.toStorageString());
      await WidgetSyncService.syncUsageToWidget(fresh);

      if (mounted) {
        setState(() {
          _usage = fresh;
          _loading = false;
          _errorMessage = null;
        });
        if (showFeedback) {
          final timeStr = DateFormat('HH:mm').format(fresh.lastUpdated.toLocal());
          final h5 = fresh.fiveHour.clampedUtilization.round();
          final d7 = fresh.sevenDay.clampedUtilization.round();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Yangilandi ($timeStr) • 5h: $h5%, Weekly: $d7%'),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _errorMessage = e.toString();
        });
        if (showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Yangilab bo\'lmadi: $e')),
          );
        }
      }
    }
  }

  Future<void> _openConnectScreen() async {
    final result = await Navigator.of(context).push<ClaudeUsage?>(
      MaterialPageRoute(builder: (_) => const ConnectClaudeScreen()),
    );
    if (result != null && mounted) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cachedUsagePrefKey, result.toStorageString());
      await WidgetSyncService.syncUsageToWidget(result);
      // Warm up the background WebView with the fresh logged-in session
      _silentWebLoaded = false;
      _silentWebController?.loadRequest(Uri.parse('https://claude.ai/new'));
      setState(() {
        _usage = result;
        _errorMessage = null;
      });
    }
  }

  UsageWindow get _activeWindow =>
      _selectedWindowIndex == 0 ? _usage.sevenDay : _usage.fiveHour;

  String _resetHeadline(UsageWindow window) {
    final diff = window.timeUntilReset;
    if (diff == null) return '--';
    if (diff == Duration.zero) return 'Now';
    if (diff.inDays >= 1) {
      final d = diff.inDays;
      return d == 1 ? '1 day' : '$d days';
    }
    final h = diff.inHours;
    final m = diff.inMinutes % 60;
    if (h > 0) return '${h}h ${m}m';
    return '${m}m';
  }

  String _resetDateSubtitle(UsageWindow window) {
    final dt = window.resetsAt?.toLocal();
    if (dt == null) return 'Not scheduled';
    return DateFormat('EEE, MMM d • HH:mm').format(dt);
  }

  String _shortTimeLeft(UsageWindow window) {
    final diff = window.timeUntilReset;
    if (diff == null) return '--';
    if (diff == Duration.zero) return '0m';
    if (diff.inDays >= 1) return '${diff.inDays}d';
    if (diff.inHours >= 1) return '${diff.inHours}h';
    return '${diff.inMinutes}m';
  }

  String _timeLeftLabel(UsageWindow window) {
    final diff = window.timeUntilReset;
    if (diff != null && diff.inDays >= 1) return 'Days Left';
    return 'Time Left';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgDark,
      body: Stack(
        children: [
          // Full-size active WebView placed behind the opaque dark background
          // so Android Chromium never throttles fetch() or Cloudflare cookies.
          if (_silentWebController != null)
            Positioned(
              left: 0,
              top: 0,
              width: 320,
              height: 480,
              child: IgnorePointer(
                child: WebViewWidget(controller: _silentWebController!),
              ),
            ),
          Positioned.fill(
            child: ColoredBox(
              color: AppColors.bgDark,
              child: CustomPaint(painter: BackgroundBlobsPainter()),
            ),
          ),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                _buildTopHeader(),
                Expanded(
                  child: IndexedStack(
                    index: _navIndex,
                    children: [
                      _buildHomeTab(),
                      _buildStatsTab(),
                      ApprovalsTab(
                        onPendingCountChanged: (count) {
                          if (mounted && count != _pendingApprovalsCount) {
                            setState(() => _pendingApprovalsCount = count);
                          }
                        },
                      ),
                      _buildSettingsTab(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: _buildBottomNav(),
    );
  }

  Widget _buildTopHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Row(
        children: [
          const ClaudeStarburstLogo(size: 32, color: AppColors.coral),
          const SizedBox(width: 10),
          const Text(
            'Claude',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 26,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
          ),
          const Spacer(),
          InkWell(
            onTap: _loading ? null : () => _refreshUsage(showFeedback: true),
            borderRadius: BorderRadius.circular(22),
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: AppColors.pillTrack.withValues(alpha: 0.9),
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppColors.cardBorder.withValues(alpha: 0.7),
                ),
              ),
              child: _loading
                  ? const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.coral,
                        ),
                      ),
                    )
                  : const Icon(
                      Icons.refresh_rounded,
                      color: Color(0xFFD0D9EA),
                      size: 21,
                    ),
            ),
          ),
          const SizedBox(width: 10),
          InkWell(
            onTap: _openConnectScreen,
            borderRadius: BorderRadius.circular(22),
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: AppColors.pillTrack.withValues(alpha: 0.9),
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppColors.cardBorder.withValues(alpha: 0.7),
                ),
              ),
              child: const Icon(
                Icons.settings_outlined,
                color: Color(0xFFD0D9EA),
                size: 21,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHomeTab() {
    final win = _activeWindow;
    final pct = win.clampedUtilization.round();
    final rem = win.remainingPercent.round();
    final updatedStr = DateFormat('HH:mm').format(_usage.lastUpdated.toLocal());

    return RefreshIndicator(
      color: AppColors.coral,
      backgroundColor: AppColors.cardSurface,
      onRefresh: () => _refreshUsage(showFeedback: true),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          children: [
            // Segmented Toggle Pill (Weekly / 5 Hours)
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppColors.pillTrack,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: AppColors.cardBorder.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _segmentButton(
                    index: 0,
                    icon: Icons.calendar_today_rounded,
                    label: 'Weekly',
                  ),
                  _segmentButton(
                    index: 1,
                    icon: Icons.access_time_rounded,
                    label: '5 Hours',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 26),

            // Big Circular Progress Ring
            CircularLimitRing(
              percent: win.clampedUtilization,
              size: 210,
              strokeWidth: 18,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$pct%',
                    style: const TextStyle(
                      color: AppColors.creamPill,
                      fontSize: 48,
                      fontWeight: FontWeight.w800,
                      height: 1.05,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Used',
                    style: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Subtitle below ring
            RichText(
              text: TextSpan(
                children: [
                  TextSpan(
                    text: '$pct%',
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  TextSpan(
                    text: '  / 100%  •  ${_usage.planName}',
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),

            // Secondary Row: Mini Ring | Resets in
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CircularLimitRing(
                  percent: win.clampedUtilization,
                  size: 62,
                  strokeWidth: 6,
                  child: Text(
                    '$pct%',
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 22),
                  width: 1,
                  height: 46,
                  color: AppColors.cardBorder,
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Resets in',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _resetHeadline(win),
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _resetDateSubtitle(win),
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 24),

            // Status / Connect Action Card
            InkWell(
              onTap: (_usage.isDemo || _errorMessage != null)
                  ? _openConnectScreen
                  : () => _refreshUsage(showFeedback: true),
              borderRadius: BorderRadius.circular(20),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  color: AppColors.cardSurface.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppColors.cardBorder.withValues(alpha: 0.7),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _usage.isDemo
                          ? Icons.workspace_premium_rounded
                          : Icons.sync_rounded,
                      color: AppColors.coral,
                      size: 30,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _usage.isDemo
                                ? 'Connect Claude Account'
                                : '${_usage.planName} Connected',
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _errorMessage != null
                                ? 'Tap to sync via Claude.ai browser'
                                : _usage.isDemo
                                    ? 'Sign in to track your real limits'
                                    : 'Updated at $updatedStr • Tap to sync',
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12.5,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.textMuted,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Quick Stats Card
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
              decoration: BoxDecoration(
                color: AppColors.cardSurface.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AppColors.cardBorder.withValues(alpha: 0.7),
                ),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.bar_chart_rounded,
                        color: AppColors.creamPill,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Quick Stats',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () => setState(() => _navIndex = 1),
                        child: const Row(
                          children: [
                            Text(
                              'See more',
                              style: TextStyle(
                                color: AppColors.textMuted,
                                fontSize: 13,
                              ),
                            ),
                            SizedBox(width: 2),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: AppColors.textMuted,
                              size: 18,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: _quickStatCol(
                          icon: Icons.chat_bubble_outline_rounded,
                          value: '$pct%',
                          label: 'Used',
                        ),
                      ),
                      Expanded(
                        child: _quickStatCol(
                          icon: Icons.sync_rounded,
                          value: '$rem%',
                          label: 'Remaining',
                        ),
                      ),
                      Expanded(
                        child: _quickStatCol(
                          icon: Icons.calendar_today_outlined,
                          value: _shortTimeLeft(win),
                          label: _timeLeftLabel(win),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _segmentButton({
    required int index,
    required IconData icon,
    required String label,
  }) {
    final active = _selectedWindowIndex == index;
    return GestureDetector(
      onTap: () => setState(() => _selectedWindowIndex = index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: active ? AppColors.creamPill : Colors.transparent,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: active ? AppColors.bgDark : AppColors.textMuted,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: active ? AppColors.bgDark : AppColors.textMuted,
                fontSize: 14,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _quickStatCol({
    required IconData icon,
    required String value,
    required String label,
  }) {
    return Column(
      children: [
        Icon(icon, color: AppColors.coral, size: 22),
        const SizedBox(height: 8),
        Text(
          value,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(
            color: AppColors.textMuted,
            fontSize: 12,
          ),
        ),
      ],
    );
  }

  Widget _buildStatsTab() {
    final updatedStr = DateFormat('HH:mm').format(_usage.lastUpdated.toLocal());

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        const Text(
          'All Usage Limits',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 14),
        _detailLimitCard(
          title: '5-Hour Session',
          subtitle: 'Current 5-hour rolling window',
          window: _usage.fiveHour,
          icon: Icons.bolt_rounded,
        ),
        const SizedBox(height: 12),
        _detailLimitCard(
          title: 'Weekly Limit (7 Days)',
          subtitle: 'All models combined',
          window: _usage.sevenDay,
          icon: Icons.calendar_today_rounded,
        ),
        if (_usage.sevenDayOpus != null) ...[
          const SizedBox(height: 12),
          _detailLimitCard(
            title: 'Opus Weekly Limit',
            subtitle: 'Dedicated Claude Opus quota',
            window: _usage.sevenDayOpus!,
            icon: Icons.auto_awesome_rounded,
          ),
        ],
        const SizedBox(height: 20),
        const Text(
          'Home Screen Widget Preview',
          style: TextStyle(
            color: AppColors.textMuted,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        _buildWidgetPreviewCard(updatedStr),
        const SizedBox(height: 14),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.coral,
            foregroundColor: AppColors.bgDark,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          onPressed: () async {
            await WidgetSyncService.syncUsageToWidget(_usage);
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Home screen widget updated!')),
            );
          },
          icon: const Icon(Icons.widgets_rounded),
          label: const Text(
            'Update Home Widget',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _detailLimitCard({
    required String title,
    required String subtitle,
    required UsageWindow window,
    required IconData icon,
  }) {
    final pct = window.clampedUtilization.round();
    final rem = window.remainingPercent.round();
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.cardSurface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.cardBorder.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: AppColors.coral.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: AppColors.coral, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '$pct%',
                style: const TextStyle(
                  color: AppColors.creamPill,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: pct / 100.0,
              minHeight: 8,
              backgroundColor: AppColors.ringTrack,
              valueColor: const AlwaysStoppedAnimation<Color>(AppColors.coral),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Remaining: $rem%',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                'Resets: ${_resetHeadline(window)}',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWidgetPreviewCard(String updatedStr) {
    final fivePct = _usage.fiveHour.clampedUtilization.round();
    final sevenPct = _usage.sevenDay.clampedUtilization.round();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF17233D), Color(0xFF121B30), Color(0xFF251E2E)],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF3A496B)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const ClaudeStarburstLogo(size: 20, color: AppColors.coral),
              const SizedBox(width: 7),
              const Text(
                'Claude',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 6),
              const Text(
                'Usage Tracker',
                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
              const Spacer(),
              const Icon(Icons.refresh_rounded, color: AppColors.textPrimary, size: 18),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  children: [
                    const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.calendar_today_outlined, size: 12, color: Color(0xFFD5DEEE)),
                        SizedBox(width: 4),
                        Text(
                          'Weekly Limit',
                          style: TextStyle(
                            color: Color(0xFFE2E8F5),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    CircularLimitRing(
                      percent: _usage.sevenDay.clampedUtilization,
                      size: 82,
                      strokeWidth: 8,
                      child: Text(
                        '$sevenPct%',
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Resets in ${_resetHeadline(_usage.sevenDay)}',
                      style: const TextStyle(color: Color(0xFFA8B5CC), fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  children: [
                    const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.access_time_rounded, size: 12, color: Color(0xFFD5DEEE)),
                        SizedBox(width: 4),
                        Text(
                          '5-Hour Limit',
                          style: TextStyle(
                            color: Color(0xFFE2E8F5),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    CircularLimitRing(
                      percent: _usage.fiveHour.clampedUtilization,
                      size: 82,
                      strokeWidth: 8,
                      child: Text(
                        '$fivePct%',
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Resets in ${_resetHeadline(_usage.fiveHour)}',
                      style: const TextStyle(color: Color(0xFFA8B5CC), fontSize: 10.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        const Text(
          'Settings',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 14),
        _settingsTile(
          icon: Icons.public_rounded,
          title: 'Claude.ai Login & Sync',
          subtitle: 'Open in-app browser to sync real limits',
          onTap: _openConnectScreen,
        ),
        const SizedBox(height: 12),
        _settingsTile(
          icon: Icons.refresh_rounded,
          title: 'Refresh Usage Now',
          subtitle: 'Fetch latest limits immediately',
          onTap: () => _refreshUsage(showFeedback: true),
        ),
        const SizedBox(height: 12),
        _settingsTile(
          icon: Icons.widgets_outlined,
          title: 'Add Home Screen Widget',
          subtitle: 'Long-press phone home screen → Widgets → Claude Limitlar',
          onTap: () async {
            await WidgetSyncService.syncUsageToWidget(_usage);
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Widget data synced!')),
            );
          },
        ),
      ],
    );
  }

  Widget _settingsTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.cardSurface.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.cardBorder.withValues(alpha: 0.7)),
        ),
        child: Row(
          children: [
            Icon(icon, color: AppColors.coral, size: 24),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomNav() {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.bgNav,
        border: Border(
          top: BorderSide(color: AppColors.cardBorder, width: 0.8),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _navItem(0, Icons.home_rounded, 'Home'),
              _navItem(1, Icons.bar_chart_rounded, 'Stats'),
              _navItem(
                2,
                Icons.verified_user_outlined,
                'Approvals',
                badge: _pendingApprovalsCount,
              ),
              _navItem(3, Icons.settings_outlined, 'Settings'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navItem(int index, IconData icon, String label, {int badge = 0}) {
    final active = _navIndex == index;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _navIndex = index),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  icon,
                  size: 24,
                  color: active ? AppColors.coral : AppColors.textMuted,
                ),
                if (badge > 0)
                  Positioned(
                    right: -8,
                    top: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.coral,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$badge',
                        style: const TextStyle(
                          color: AppColors.bgDark,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                color: active ? AppColors.coral : AppColors.textMuted,
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              height: 2.5,
              width: active ? 28 : 0,
              decoration: BoxDecoration(
                color: AppColors.coral,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
