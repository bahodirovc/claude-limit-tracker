import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ApprovalRequest {
  final String id;
  final String toolName;
  final String summary;
  final String cwd;
  final DateTime createdAt;

  const ApprovalRequest({
    required this.id,
    required this.toolName,
    required this.summary,
    required this.cwd,
    required this.createdAt,
  });

  factory ApprovalRequest.fromJson(Map<String, dynamic> json) {
    final ms = (json['created_at'] as num?)?.toInt() ?? 0;
    return ApprovalRequest(
      id: (json['id'] as String?) ?? '',
      toolName: (json['tool_name'] as String?) ?? 'Tool',
      summary: (json['summary'] as String?) ?? '',
      cwd: (json['cwd'] as String?) ?? '',
      createdAt: ms > 0
          ? DateTime.fromMillisecondsSinceEpoch(ms)
          : DateTime.now(),
    );
  }
}

class ApprovalHistoryItem {
  final String id;
  final String toolName;
  final String summary;
  final String decision; // 'allow' | 'deny'
  final DateTime decidedAt;

  const ApprovalHistoryItem({
    required this.id,
    required this.toolName,
    required this.summary,
    required this.decision,
    required this.decidedAt,
  });

  factory ApprovalHistoryItem.fromJson(Map<String, dynamic> json) {
    final ms = (json['decided_at'] as num?)?.toInt() ?? 0;
    return ApprovalHistoryItem(
      id: (json['id'] as String?) ?? '',
      toolName: (json['tool_name'] as String?) ?? 'Tool',
      summary: (json['summary'] as String?) ?? '',
      decision: (json['decision'] as String?) ?? 'deny',
      decidedAt: ms > 0
          ? DateTime.fromMillisecondsSinceEpoch(ms)
          : DateTime.now(),
    );
  }
}

class ApprovalService {
  static const _secureStorage = FlutterSecureStorage();
  static const _urlPrefKey = 'approval_bridge_url';
  static const _tokenSecureKey = 'approval_bridge_token';

  Future<({String url, String token})> loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString(_urlPrefKey) ?? '';
    final token = (await _secureStorage.read(key: _tokenSecureKey)) ?? '';
    return (url: url, token: token);
  }

  Future<void> saveConfig({required String url, required String token}) async {
    var cleanUrl = url.trim();
    if (cleanUrl.endsWith('/')) {
      cleanUrl = cleanUrl.substring(0, cleanUrl.length - 1);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_urlPrefKey, cleanUrl);
    await _secureStorage.write(key: _tokenSecureKey, value: token.trim());
  }

  Future<String> testConnection({
    required String url,
    required String token,
  }) async {
    var base = url.trim();
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);
    final res = await http
        .get(
          Uri.parse('$base/api/health'),
          headers: {
            'X-Auth-Token': token.trim(),
            'ngrok-skip-browser-warning': 'true',
          },
        )
        .timeout(const Duration(seconds: 6));

    if (res.statusCode == 401) {
      throw Exception('Auth Token noto\'g\'ri');
    }
    if (res.statusCode != 200) {
      throw Exception('Server javobi: HTTP ${res.statusCode}');
    }
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    return (map['host'] as String?) ?? 'PC';
  }

  Future<({List<ApprovalRequest> pending, List<ApprovalHistoryItem> history})>
      fetchPending({
    required String url,
    required String token,
  }) async {
    var base = url.trim();
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);
    final res = await http
        .get(
          Uri.parse('$base/api/pending'),
          headers: {
            'X-Auth-Token': token.trim(),
            'ngrok-skip-browser-warning': 'true',
          },
        )
        .timeout(const Duration(seconds: 5));

    if (res.statusCode == 401) {
      throw Exception('Auth Token noto\'g\'ri');
    }
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}');
    }
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    final pendingRaw = (map['pending'] as List?) ?? [];
    final historyRaw = (map['history'] as List?) ?? [];
    return (
      pending: pendingRaw
          .map((e) => ApprovalRequest.fromJson(e as Map<String, dynamic>))
          .toList(),
      history: historyRaw
          .map((e) => ApprovalHistoryItem.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Future<void> sendDecision({
    required String url,
    required String token,
    required String id,
    required String decision, // 'allow' | 'deny'
  }) async {
    var base = url.trim();
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);
    final res = await http
        .post(
          Uri.parse('$base/api/decide'),
          headers: {
            'Content-Type': 'application/json',
            'X-Auth-Token': token.trim(),
            'ngrok-skip-browser-warning': 'true',
          },
          body: jsonEncode({'id': id, 'decision': decision}),
        )
        .timeout(const Duration(seconds: 6));

    if (res.statusCode != 200) {
      throw Exception('Xatolik: HTTP ${res.statusCode}');
    }
  }
}
