import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 보안 저장소 추상화 (테스트에서 메모리·실패 구현을 주입).
abstract class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class _FlutterSecureKeyValueStore implements SecureKeyValueStore {
  const _FlutterSecureKeyValueStore();
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// refresh 토큰 보관 (#124). Android Keystore / iOS Keychain 기반 보안 저장소만 쓴다.
///
/// - 읽기 실패(백업 복원 후 키 불일치, 키 손상 등)는 "refresh 없음"으로 처리하고
///   앱을 죽이지 않는다. 이 경우 레거시 업그레이드나 재로그인 경로로 간다.
/// - 메모리 미러를 두어 single-flight 갱신 중에 저장소를 반복해서 읽지 않는다.
/// - 토큰 원문은 로그로 남기지 않는다.
class RefreshTokenStorage {
  RefreshTokenStorage._();
  static const _key = 'auth_refresh_token_v1';

  static SecureKeyValueStore _store = const _FlutterSecureKeyValueStore();
  static String? _memory;
  static bool _loaded = false;

  @visibleForTesting
  static void debugSetStore(SecureKeyValueStore store) {
    _store = store;
    _memory = null;
    _loaded = false;
  }

  /// 저장소 → 메모리 로드. 실패하면 null.
  static Future<String?> read() async {
    if (_loaded) return _memory;
    try {
      final v = await _store.read(_key);
      _memory = (v == null || v.isEmpty) ? null : v;
    } catch (e) {
      debugPrint('[RefreshTokenStorage] read failed: ${e.runtimeType}');
      _memory = null;
    }
    _loaded = true;
    return _memory;
  }

  static Future<void> save(String token) async {
    _memory = token;
    _loaded = true;
    try {
      await _store.write(_key, token);
    } catch (e) {
      // 메모리에는 남아 있어 이번 실행 동안은 동작한다. 재시작 후엔 재로그인 1회.
      debugPrint('[RefreshTokenStorage] write failed: ${e.runtimeType}');
    }
  }

  static Future<void> clear() async {
    _memory = null;
    _loaded = true;
    try {
      await _store.delete(_key);
    } catch (e) {
      debugPrint('[RefreshTokenStorage] delete failed: ${e.runtimeType}');
    }
  }
}
