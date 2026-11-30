import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// JWT 액세스 토큰을 로컬에 보관.
/// 메모리 미러를 두어 Dio 인터셉터가 각 요청마다 비동기 SharedPreferences를 기다리지 않도록 한다.
///
/// #124: access 토큰은 v2에서 1시간짜리라 탈취 피해 창이 짧다. 지금처럼 SharedPreferences에 두고,
/// 오래 사는 refresh 토큰만 보안 저장소([RefreshTokenStorage])에 둔다.
class AuthTokenStorage {
  AuthTokenStorage._();
  static const _key = 'auth_access_token_v1';
  static String? _memory;

  static String? get current => _memory;

  /// 현재 토큰의 만료 시각(JWT `exp`). 해석할 수 없으면 null.
  static DateTime? get expiresAt => decodeExpiry(_memory);

  /// 레거시(옛 서버/옛 앱이 받은 7일) 토큰이면 true. `ver` 클레임이 없는 토큰.
  /// 토큰이 없으면 false.
  static bool get isLegacy {
    final t = _memory;
    if (t == null || t.isEmpty) return false;
    final payload = decodePayload(t);
    if (payload == null) return false;
    return payload['ver'] == null;
  }

  /// 앱 시작 시 1회 호출 — 디스크 → 메모리 로드.
  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _memory = prefs.getString(_key);
  }

  static Future<void> save(String token) async {
    _memory = token;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, token);
  }

  static Future<void> clear() async {
    _memory = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  /// JWT payload 디코드(서명 검증 없음 — 만료 판단용). 실패하면 null.
  static Map<String, dynamic>? decodePayload(String? token) {
    if (token == null) return null;
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final decoded = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static DateTime? decodeExpiry(String? token) {
    final exp = decodePayload(token)?['exp'];
    if (exp is num) {
      return DateTime.fromMillisecondsSinceEpoch((exp * 1000).toInt(), isUtc: true);
    }
    return null;
  }
}
