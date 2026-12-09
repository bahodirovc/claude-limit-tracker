import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../models/claude_usage.dart';
import '../services/claude_api_service.dart';
import '../services/widget_sync_service.dart';

class ConnectClaudeScreen extends StatefulWidget {
  const ConnectClaudeScreen({super.key});

  @override
  State<ConnectClaudeScreen> createState() => _ConnectClaudeScreenState();
}

class _ConnectClaudeScreenState extends State<ConnectClaudeScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  WebViewController? _webController;
  final _api = ClaudeApiService();
  final _sessionCtrl = TextEditingController();
  bool _busy = false;
  String _status = 'Claude.ai hisobingizga kiring, so\'ng "Sinxronlash" ni bosing.';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    if (!kIsWeb) {
      _webController = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..addJavaScriptChannel(
          'ClaudeSync',
          onMessageReceived: (JavaScriptMessage message) {
            _handleWebViewSyncResult(message.message);
          },
        )
        ..setUserAgent(
          defaultTargetPlatform == TargetPlatform.iOS
              ? 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1'
              : 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
        )
        ..loadRequest(Uri.parse('https://claude.ai/login'));
    }

    _loadSavedKey();
  }

  Future<void> _loadSavedKey() async {
    final existing = await _api.getSessionKey();
    if (existing != null && mounted) {
      _sessionCtrl.text = existing;
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _sessionCtrl.dispose();
    super.dispose();
  }

  Future<void> _syncFromWebView() async {
    final controller = _webController;
    if (controller == null) return;

    setState(() {
      _busy = true;
      _status = 'Ma\'lumotlar olinmoqda...';
    });

    try {
      const js = '''
        (async () => {
          try {
            const orgRes = await fetch('https://claude.ai/api/organizations', { credentials: 'include' });
            if (!orgRes.ok) {
              ClaudeSync.postMessage(JSON.stringify({ error: 'HTTP ' + orgRes.status }));
              return;
            }
            const orgs = await orgRes.json();
            if (!Array.isArray(orgs) || orgs.length === 0) {
              ClaudeSync.postMessage(JSON.stringify({ error: 'Tashkilot topilmadi' }));
              return;
            }
            const org = orgs[0];
            const usageRes = await fetch('https://claude.ai/api/organizations/' + org.uuid + '/usage', { credentials: 'include' });
            if (!usageRes.ok) {
              ClaudeSync.postMessage(JSON.stringify({ error: 'Usage HTTP ' + usageRes.status }));
              return;
            }
            const usage = await usageRes.json();
            ClaudeSync.postMessage(JSON.stringify({
              orgId: org.uuid,
              capabilities: org.capabilities || [],
              usage: usage
            }));
          } catch (e) {
            ClaudeSync.postMessage(JSON.stringify({ error: String(e) }));
          }
        })();
      ''';

      await controller.runJavaScript(js);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = 'Xatolik: $e';
        });
      }
    }
  }

  Future<void> _handleWebViewSyncResult(String jsonString) async {
    try {
      final decoded = jsonDecode(jsonString);
      if (decoded is! Map<String, dynamic>) {
        throw Exception('Kutilmagan javob formati');
      }

      if (decoded.containsKey('error')) {
        throw Exception(decoded['error']);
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

      final usage = ClaudeUsage.fromApiJson(
        usageMap,
        planName: planName,
      );

      final orgId = decoded['orgId'] as String?;
      final liveCookies = await _api.getNativeWebViewCookies();
      if (orgId != null && orgId.isNotEmpty) {
        await _api.saveSession(
          sessionKey: _sessionCtrl.text.trim(),
          fullCookies: liveCookies,
          orgId: orgId,
          planName: planName,
        );
        if (liveCookies != null && liveCookies.isNotEmpty) {
          await WidgetSyncService.saveWidgetAuth(
            orgId: orgId,
            cookies: liveCookies,
          );
        }
      }

      if (!mounted) return;
      Navigator.of(context).pop(usage);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = 'Xatolik: $e. Avval hisobga to\'liq kirganingizga ishonch hosil qiling.';
        });
      }
    }
  }

  Future<void> _saveManualSessionKey() async {
    final key = _sessionCtrl.text.trim();
    if (key.isEmpty) return;

    setState(() => _busy = true);
    try {
      await _api.saveSession(sessionKey: key);
      final usage = await _api.fetchUsage();
      if (!mounted) return;
      Navigator.of(context).pop(usage);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Xatolik: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Claude.ai ulash'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.public), text: 'Brauzer orqali'),
            Tab(icon: Icon(Icons.key), text: 'Session Key'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          Column(
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _status,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _busy ? null : _syncFromWebView,
                      child: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Sinxronlash'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _webController != null
                    ? WebViewWidget(controller: _webController!)
                    : const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'Ichki brauzer (WebView) faqat Android/iOS ilovada ishlaydi. Web ko\'rish rejimida "Session Key" bo\'limidan foydalaning.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Brauzer cookie\'sidan olingan `sessionKey` qiymatini kiriting (fon rejimida avtomatik yangilanish uchun ham foydali):',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _sessionCtrl,
                  decoration: const InputDecoration(
                    labelText: 'sessionKey (sk-ant-sid01-...)',
                    border: OutlineInputBorder(),
                  ),
                  obscureText: true,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy ? null : _saveManualSessionKey,
                  child: const Text('Saqlash va tekshirish'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () async {
                    await _api.clearSession();
                    _sessionCtrl.clear();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Sessiya o\'chirildi')),
                    );
                  },
                  child: const Text('Sessiyani tozalash'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
