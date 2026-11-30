import 'dart:async';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import 'analytics/analytics_service.dart';
import 'api_client.dart';
import 'auth_token_storage.dart';
import 'refresh_token_storage.dart';

/// refresh 결과 (#124)
enum RefreshResult {
  /// 새 access/refresh 저장 완료
  success,

  /// 서버가 거부(401/404) 또는 refresh 토큰 없음 → 진짜 로그아웃 대상
  rejected,

  /// 네트워크·타임아웃·5xx·429 → 로그아웃하지 않고 토큰 유지
  transientFailure,
}

/// 레거시 토큰 전환 결과 (#124)
enum UpgradeResult { notNeeded, success, expired, conflict, transient }

/// 인터셉터가 의존하는 최소 인터페이스 (테스트에서 가짜 구현 주입).
abstract class TokenRefresher {
  Future<RefreshResult> refresh();
}

/// 세션 갱신 담당 (#124).
///
/// - [refresh]는 single-flight: 동시에 여러 번 불려도 서버 호출은 1회이고 같은 Future를 나눠 받는다.
/// - `/auth/*` 호출은 **인터셉터가 없는 별도 Dio**로 한다(401 → refresh → 401 재귀 방지).
/// - 진행 중에 로그아웃·재로그인([onSessionCleared])이 일어나면 받은 토큰을 저장하지 않는다.
/// - 토큰 원문은 로그·Analytics에 남기지 않는다.
class AuthSession implements TokenRefresher {
  AuthSession._();
  static final AuthSession instance = AuthSession._();

  /// 테스트용 독립 인스턴스.
  @visibleForTesting
  factory AuthSession.forTest(Dio dio) => AuthSession._().._dio = dio;

  /// 새 앱이 모든 요청에 붙이는 헤더. 옛 서버는 무시한다(하위 호환).
  static Map<String, String> get clientHeaders => {
        'X-Auth-Version': '2',
        'X-Client-Platform': _platform,
      };

  static String get _platform {
    try {
      if (Platform.isAndroid) return 'android';
      if (Platform.isIOS) return 'ios';
    } catch (_) {}
    return 'other';
  }

  Dio? _dio;
  Dio get _http => _dio ??= Dio(BaseOptions(
        baseUrl: ApiClient.baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ));

  Future<RefreshResult>? _refreshInflight;
  Future<UpgradeResult>? _upgradeInflight;

  /// 로그아웃·재로그인마다 증가. 진행 중 응답이 이전 세션 것인지 판별한다.
  int _generation = 0;

  /// [SessionManager.clearAll]에서 호출.
  void onSessionCleared() {
    _generation++;
  }

  /// 단위 테스트에서 서버 호출 수 검증용
  @visibleForTesting
  int refreshCallCount = 0;

  // ─── refresh ─────────────────────────────────────────────────────
  @override
  Future<RefreshResult> refresh() {
    final existing = _refreshInflight;
    if (existing != null) return existing;
    final f = _doRefresh().whenComplete(() => _refreshInflight = null);
    _refreshInflight = f;
    return f;
  }

  Future<RefreshResult> _doRefresh() async {
    final gen = _generation;
    final rt = await RefreshTokenStorage.read();
    if (rt == null) {
      // refresh 없음(레거시 토큰만 있거나 보안 저장소 읽기 실패). 레거시 전환은
      // 시작·복귀 훅에서만 한다 — 여기 왔다는 건 access가 이미 401을 받았다는 뜻이라
      // 레거시 토큰으로는 전환도 불가능하다.
      _log(AnalyticsEvents.authRefresh, 'rejected');
      return RefreshResult.rejected;
    }
    refreshCallCount++;
    try {
      final res = await _http.post(
        '/auth/refresh',
        data: {'refresh_token': rt},
        options: Options(headers: clientHeaders),
      );
      if (gen != _generation) return RefreshResult.rejected;
      final ok = await _savePair(res.data);
      _log(AnalyticsEvents.authRefresh, ok ? 'success' : 'transient');
      return ok ? RefreshResult.success : RefreshResult.transientFailure;
    } on DioException catch (e) {
      final s = e.response?.statusCode;
      // 404: 옛 서버(롤백)에 /auth/refresh 없음 → 갱신 불가로 본다.
      if (s == 401 || s == 404) {
        _log(AnalyticsEvents.authRefresh, 'rejected');
        return RefreshResult.rejected;
      }
      debugPrint('[AuthSession] refresh transient: ${e.type} $s');
      _log(AnalyticsEvents.authRefresh, 'transient');
      return RefreshResult.transientFailure;
    } catch (e) {
      debugPrint('[AuthSession] refresh error: ${e.runtimeType}');
      _log(AnalyticsEvents.authRefresh, 'transient');
      return RefreshResult.transientFailure;
    }
  }

  // ─── 레거시 전환 (1회) ────────────────────────────────────────────
  /// 저장된 access가 레거시(ver 없음)이고 refresh가 없으면 `/auth/upgrade`로 1회 전환.
  Future<UpgradeResult> upgradeLegacyIfNeeded() {
    final existing = _upgradeInflight;
    if (existing != null) return existing;
    final f = _doUpgrade().whenComplete(() => _upgradeInflight = null);
    _upgradeInflight = f;
    return f;
  }

  Future<UpgradeResult> _doUpgrade() async {
    final legacy = AuthTokenStorage.current;
    if (legacy == null || legacy.isEmpty || !AuthTokenStorage.isLegacy) {
      return UpgradeResult.notNeeded;
    }
    if (await RefreshTokenStorage.read() != null) return UpgradeResult.notNeeded;
    final gen = _generation;
    try {
      final res = await _http.post(
        '/auth/upgrade',
        options: Options(headers: {
          ...clientHeaders,
          'Authorization': 'Bearer $legacy',
        }),
      );
      if (gen != _generation) return UpgradeResult.transient;
      final ok = await _savePair(res.data);
      final r = ok ? UpgradeResult.success : UpgradeResult.transient;
      _log(AnalyticsEvents.authLegacyUpgrade, ok ? 'success' : 'transient');
      return r;
    } on DioException catch (e) {
      final s = e.response?.statusCode;
      if (s == 401) {
        _log(AnalyticsEvents.authLegacyUpgrade, 'expired');
        return UpgradeResult.expired;
      }
      if (s == 409) {
        _log(AnalyticsEvents.authLegacyUpgrade, 'conflict');
        return UpgradeResult.conflict;
      }
      // 404(옛 서버)·400·네트워크·5xx → 레거시 토큰으로 계속 사용, 다음 시작·복귀 때 재시도
      _log(AnalyticsEvents.authLegacyUpgrade, 'transient');
      return UpgradeResult.transient;
    } catch (e) {
      _log(AnalyticsEvents.authLegacyUpgrade, 'transient');
      return UpgradeResult.transient;
    }
  }

  // ─── 선제 갱신 ────────────────────────────────────────────────────
  /// access 남은 시간이 [skew] 미만(또는 만료)이면 refresh 1회.
  /// 거부되면 강제 로그아웃까지 처리한다. 레거시 토큰이면 아무 것도 하지 않는다.
  Future<RefreshResult?> ensureFreshAccessToken({
    Duration skew = const Duration(minutes: 5),
  }) async {
    final token = AuthTokenStorage.current;
    if (token == null || token.isEmpty || AuthTokenStorage.isLegacy) return null;
    final exp = AuthTokenStorage.expiresAt;
    if (exp == null) return null;
    if (exp.isAfter(DateTime.now().toUtc().add(skew))) return null;
    final r = await refresh();
    if (r == RefreshResult.rejected) {
      ApiClient.handleSessionRejected('refresh_rejected');
    }
    return r;
  }

  /// 앱 시작(자동 로그인)·포그라운드 복귀 훅. 첫 프레임을 막지 않도록 await 없이 호출한다.
  Future<void> onAppForeground() async {
    final token = AuthTokenStorage.current;
    if (token == null || token.isEmpty) return;
    final up = await upgradeLegacyIfNeeded();
    if (up == UpgradeResult.expired || up == UpgradeResult.conflict) {
      ApiClient.handleSessionRejected('no_refresh');
      return;
    }
    if (up == UpgradeResult.transient) return;
    await ensureFreshAccessToken();
  }

  // ─── 로그아웃 ─────────────────────────────────────────────────────
  /// 서버 세션 폐기(best-effort, 최대 [timeout]). 실패해도 무시한다.
  /// 이후 호출자가 [SessionManager.clearAll]로 로컬 토큰을 지운다.
  Future<void> logoutRemote({Duration timeout = const Duration(seconds: 3)}) async {
    try {
      final rt = await RefreshTokenStorage.read();
      if (rt == null) return;
      await _http
          .post(
            '/auth/logout',
            data: {'refresh_token': rt},
            options: Options(headers: clientHeaders),
          )
          .timeout(timeout);
    } catch (e) {
      debugPrint('[AuthSession] logout remote skipped: ${e.runtimeType}');
    }
  }

  // ─── 내부 ────────────────────────────────────────────────────────
  /// 로그인·refresh·upgrade 응답 저장. 형식이 이상하면 false.
  static Future<bool> saveLoginResponse(Object? data) => _savePair(data);

  static Future<bool> _savePair(Object? data) async {
    if (data is! Map) return false;
    final access = data['access_token'];
    final refresh = data['refresh_token'];
    if (access is! String || access.isEmpty) return false;
    await AuthTokenStorage.save(access);
    if (refresh is String && refresh.isNotEmpty) {
      await RefreshTokenStorage.save(refresh);
    }
    return true;
  }

  void _log(String event, String value) {
    final key = event == AnalyticsEvents.authForcedLogout
        ? AnalyticsParams.reason
        : AnalyticsParams.result;
    unawaited(AnalyticsService.instance.logEvent(event, {key: value}));
  }
}
