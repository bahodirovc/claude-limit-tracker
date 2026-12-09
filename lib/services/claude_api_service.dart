import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../models/claude_usage.dart';

class ClaudeAuthException implements Exception {
  final String message;
  const ClaudeAuthException(this.message);
  @override
  String toString() => message;
}

class ClaudeCloudflareException implements Exception {
  final String message;
  const ClaudeCloudflareException(this.message);
  @override
  String toString() => message;
}

class ClaudeApiService {
  static const _storage = FlutterSecureStorage();
  static const _cookieChannel = MethodChannel('claude_limit_tracker/cookies');

  static const _sessionKeyStorage = 'claude_session_key';
  static const _fullCookiesStorage = 'claude_full_cookies';
  static const _orgIdStorage = 'claude_org_id';
  static const _planNameStorage = 'claude_plan_name';

  static const _baseUrl = 'https://claude.ai/api';
  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36';

  Future<String?> getNativeWebViewCookies() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    try {
      final cookies =
          await _cookieChannel.invokeMethod<String>('getClaudeCookies');
      if (cookies != null && cookies.trim().isNotEmpty) {
        return cookies.trim();
      }
    } catch (_) {}
    return null;
  }

  Future<void> saveSession({
    required String sessionKey,
    String? fullCookies,
    String? orgId,
    String? planName,
  }) async {
    if (sessionKey.trim().isNotEmpty) {
      await _storage.write(key: _sessionKeyStorage, value: sessionKey.trim());
    }
    if (fullCookies != null && fullCookies.trim().isNotEmpty) {
      await _storage.write(key: _fullCookiesStorage, value: fullCookies.trim());
    }
    if (orgId != null && orgId.trim().isNotEmpty) {
      await _storage.write(key: _orgIdStorage, value: orgId.trim());
    }
    if (planName != null && planName.trim().isNotEmpty) {
      await _storage.write(key: _planNameStorage, value: planName.trim());
    }
  }

  Future<String?> getSessionKey() => _storage.read(key: _sessionKeyStorage);
  Future<String?> getFullCookies() => _storage.read(key: _fullCookiesStorage);
  Future<String?> getOrgId() => _storage.read(key: _orgIdStorage);
  Future<String?> getPlanName() => _storage.read(key: _planNameStorage);

  Future<bool> hasAnyCredentials() async {
    final full = await getFullCookies();
    if (full != null && full.isNotEmpty) return true;
    final key = await getSessionKey();
    if (key != null && key.isNotEmpty) return true;
    final live = await getNativeWebViewCookies();
    return live != null && live.isNotEmpty;
  }

  Future<void> clearSession() async {
    await _storage.delete(key: _sessionKeyStorage);
    await _storage.delete(key: _fullCookiesStorage);
    await _storage.delete(key: _orgIdStorage);
    await _storage.delete(key: _planNameStorage);
  }

  Map<String, String> _headersFromCookieHeader(String cookieHeader) => {
        'Cookie': cookieHeader,
        'Accept': 'application/json',
        'User-Agent': _userAgent,
        'Referer': 'https://claude.ai/',
      };

  Future<String?> _resolveCookieHeader() async {
    final liveCookies = await getNativeWebViewCookies();
    if (liveCookies != null && liveCookies.contains('sessionKey=')) {
      await _storage.write(key: _fullCookiesStorage, value: liveCookies);
      return liveCookies;
    }

    final savedFull = await getFullCookies();
    if (savedFull != null && savedFull.isNotEmpty) {
      return savedFull;
    }

    final sessionKey = await getSessionKey();
    if (sessionKey != null && sessionKey.isNotEmpty) {
      return 'sessionKey=$sessionKey';
    }

    if (liveCookies != null && liveCookies.isNotEmpty) {
      return liveCookies;
    }
    return null;
  }

  Future<({String orgId, String planName})> fetchPrimaryOrganization(
    String cookieHeader,
  ) async {
    final uri = Uri.parse('$_baseUrl/organizations');
    final response =
        await http.get(uri, headers: _headersFromCookieHeader(cookieHeader));

    _checkResponseErrors(response);

    final decoded = jsonDecode(response.body);
    if (decoded is! List || decoded.isEmpty) {
      throw const ClaudeAuthException('Tashkilot (organization) topilmadi.');
    }

    final firstOrg = decoded.first as Map<String, dynamic>;
    final orgId = firstOrg['uuid'] as String?;
    if (orgId == null || orgId.isEmpty) {
      throw const ClaudeAuthException('Organization UUID topilmadi.');
    }

    final capabilities =
        (firstOrg['capabilities'] as List?)?.map((e) => e.toString()).toList() ??
            [];
    final planName = capabilities.contains('claude_max')
        ? 'Claude Max'
        : capabilities.contains('pro')
            ? 'Claude Pro'
            : 'Claude';

    await _storage.write(key: _orgIdStorage, value: orgId);
    await _storage.write(key: _planNameStorage, value: planName);

    return (orgId: orgId, planName: planName);
  }

  Future<ClaudeUsage> fetchUsage() async {
    final cookieHeader = await _resolveCookieHeader();
    if (cookieHeader == null || cookieHeader.isEmpty) {
      throw const ClaudeAuthException(
        'Claude.ai hisobiga ulanilmagan. Sozlamalardan kiring.',
      );
    }

    var orgId = await getOrgId();
    var planName = await getPlanName() ?? 'Claude Pro';

    if (orgId == null || orgId.isEmpty) {
      final org = await fetchPrimaryOrganization(cookieHeader);
      orgId = org.orgId;
      planName = org.planName;
    }

    final uri = Uri.parse('$_baseUrl/organizations/$orgId/usage');
    final response =
        await http.get(uri, headers: _headersFromCookieHeader(cookieHeader));

    _checkResponseErrors(response);

    final jsonMap = jsonDecode(response.body) as Map<String, dynamic>;
    return ClaudeUsage.fromApiJson(jsonMap, planName: planName);
  }

  void _checkResponseErrors(http.Response response) {
    if (response.statusCode == 401 || response.statusCode == 403) {
      final bodyLower = response.body.toLowerCase();
      if (bodyLower.contains('cloudflare') ||
          bodyLower.contains('just a moment')) {
        throw const ClaudeCloudflareException(
          'Cloudflare tekshiruvi chiqdi. Ilova ichidagi brauzer orqali yangilang.',
        );
      }
      throw const ClaudeAuthException(
        'Sessiya muddati tugagan yoki noto\'g\'ri. Qaytadan kiring.',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Server xatosi: ${response.statusCode}');
    }
  }
}
