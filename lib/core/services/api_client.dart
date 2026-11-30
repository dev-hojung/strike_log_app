import 'dart:async';

import 'package:dio/dio.dart';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'analytics/analytics_service.dart';
import 'auth_session.dart';
import 'auth_token_storage.dart';

/// API 통신을 위한 Dio 클라이언트 싱글톤 클래스.
///
/// - `Authorization: Bearer <token>`, `X-Auth-Version: 2` 자동 부착
/// - 401 수신 시 refresh 1회(single-flight) → 원래 요청 1회 재시도 (#124)
///   refresh가 거부될 때만 [onUnauthorized] 콜백 호출 (메인에서 로그아웃 처리에 연결)
/// - 403 + code='club_trial_expired' 수신 시 [onClubTrialExpired] 콜백 호출
class ApiClient {
  static final ApiClient _instance = ApiClient._internal();
  late Dio dio;

  /// 세션이 진짜로 끝났을 때(refresh 거부) 실행할 콜백. main.dart에서 강제 로그아웃 구현에 사용.
  static void Function()? onUnauthorized;

  /// 403 + club_trial_expired 수신 시 실행할 콜백.
  /// main.dart에서 appNavigatorKey를 이용해 TrialExpiredDialog 표시에 연결한다.
  static void Function()? onClubTrialExpired;

  /// 동시에 여러 경로에서 세션 거부가 확정될 때 [onUnauthorized]가 중복 호출되는 것을
  /// 방지하기 위한 가드. 재로그인 성공 시 [resetUnauthorizedGuard]로 해제.
  static bool _handlingUnauthorized = false;

  /// 재로그인 등 새 세션 진입 시 호출하여 가드를 해제한다.
  static void resetUnauthorizedGuard() {
    _handlingUnauthorized = false;
  }

  /// refresh 거부 등으로 세션이 끝났을 때 강제 로그아웃을 1회만 실행한다.
  /// [reason]: refresh_rejected | no_refresh | retry_401 (Analytics `auth_forced_logout`)
  static void handleSessionRejected(String reason) {
    if (_handlingUnauthorized) return;
    _handlingUnauthorized = true;
    unawaited(AnalyticsService.instance.logEvent(
      AnalyticsEvents.authForcedLogout,
      {AnalyticsParams.reason: reason},
    ));
    onUnauthorized?.call();
  }

  /// 빌드 시 `--dart-define=API_BASE_URL=...`로 주입된 값을 우선 사용한다.
  /// 값이 비어 있으면 개발용 로컬 분기로 폴백.
  ///
  /// 운영 빌드:
  ///   flutter build appbundle --release \
  ///     --dart-define=API_BASE_URL=https://strikelogapi-production.up.railway.app
  static const String _envBaseUrl =
      String.fromEnvironment('API_BASE_URL');

  /// 운영 빌드에서 dart-define을 빠뜨려도 실기기에서 죽지 않도록 하는 안전망.
  static const String _productionBaseUrl =
      'https://strikelogapi-production.up.railway.app';

  static String get baseUrl {
    if (_envBaseUrl.isNotEmpty) return _envBaseUrl;
    // release 빌드에서 dart-define이 누락된 경우 운영 URL로 폴백.
    // (debug 빌드는 기존 로컬 분기 유지)
    if (kReleaseMode) return _productionBaseUrl;
    if (Platform.isAndroid) {
      return 'http://10.0.2.2:3001';
    } else {
      return 'http://127.0.0.1:3001';
    }
  }

  factory ApiClient() {
    return _instance;
  }

  ApiClient._internal() {
    dio = Dio(BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
    ));

    dio.interceptors.add(AuthInterceptor(
      dio: dio,
      refresher: AuthSession.instance,
      tokenProvider: () => AuthTokenStorage.current,
      onSessionRejected: handleSessionRejected,
      onClubTrialExpired: () => onClubTrialExpired?.call(),
    ));

    // LogInterceptor는 요청/응답 바디(JWT·비밀번호 등)를 logcat에 남기므로
    // release 빌드에서는 절대 등록하지 않는다.
    if (!kReleaseMode) {
      dio.interceptors.add(LogInterceptor(
        requestBody: true,
        responseBody: true,
      ));
    }
  }
}

/// 인증 헤더 부착 + 401 자동 갱신 인터셉터 (#124).
///
/// 401 처리 규칙
/// - 인증 헤더가 없던 요청, 로그인·가입·비밀번호 찾기·`/auth/*` → 그대로 전달 (refresh·로그아웃 없음)
/// - 401 본문 `code`가 token_expired/token_invalid가 아닌 다른 값 → 그대로 전달
/// - 재시도한 요청이 또 401 → 강제 로그아웃 (`retry_401`)
/// - 요청에 쓴 토큰이 이미 바뀌었으면(다른 요청이 먼저 갱신) refresh 없이 새 토큰으로 재시도
/// - 그 밖에는 refresh(single-flight)
///   - success → 원래 요청 1회 재시도, 그 결과를 돌려준다
///   - rejected → 강제 로그아웃 (`refresh_rejected`)
///   - transientFailure → 로그아웃하지 않고 연결 오류(DioExceptionType.connectionError)로 바꿔 전달
class AuthInterceptor extends Interceptor {
  AuthInterceptor({
    required this.dio,
    required this.refresher,
    required this.tokenProvider,
    required this.onSessionRejected,
    this.onClubTrialExpired,
  });

  final Dio dio;
  final TokenRefresher refresher;
  final String? Function() tokenProvider;
  final void Function(String reason) onSessionRejected;
  final void Function()? onClubTrialExpired;

  static const retriedKey = 'authRetried';

  /// refresh·로그아웃 대상에서 빼는 경로 (접두어 비교)
  static const _excludedPrefixes = <String>[
    '/users/login',
    '/users/signup',
    '/users/forgot-password',
    '/auth/',
  ];

  static bool isExcludedPath(String path) {
    // baseUrl이 붙은 절대 URL이 와도 경로만 본다.
    final p = path.startsWith('http') ? Uri.parse(path).path : path;
    return _excludedPrefixes.any(p.startsWith);
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final token = tokenProvider();
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    // 가입 응답의 토큰은 앱이 쓰지 않고 로그인 화면으로 돌아가므로(signup_page),
    // 버려질 서버 세션이 생기지 않게 가입 요청에는 v2 헤더를 붙이지 않는다.
    if (!options.path.contains('/users/signup')) {
      options.headers.addAll(AuthSession.clientHeaders);
    }
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final status = err.response?.statusCode;
    if (status == 403) {
      final data = err.response?.data;
      final code = data is Map ? data['code'] : null;
      if (code == 'club_trial_expired') onClubTrialExpired?.call();
      handler.next(err);
      return;
    }
    if (status != 401) {
      handler.next(err);
      return;
    }

    final req = err.requestOptions;
    final sentAuth = req.headers['Authorization'];
    if (sentAuth == null || isExcludedPath(req.path)) {
      handler.next(err);
      return;
    }
    final data = err.response?.data;
    final code = data is Map ? data['code'] : null;
    if (code != null && code != 'token_expired' && code != 'token_invalid') {
      // 서비스 단의 다른 401 (세션 문제 아님)
      handler.next(err);
      return;
    }
    if (req.extra[retriedKey] == true) {
      onSessionRejected('retry_401');
      handler.next(err);
      return;
    }

    final current = tokenProvider();
    final tokenChanged = current != null &&
        current.isNotEmpty &&
        sentAuth != 'Bearer $current';
    if (!tokenChanged) {
      final result = await refresher.refresh();
      switch (result) {
        case RefreshResult.success:
          break;
        case RefreshResult.rejected:
          onSessionRejected('refresh_rejected');
          handler.next(err);
          return;
        case RefreshResult.transientFailure:
          handler.next(DioException(
            requestOptions: req,
            type: DioExceptionType.connectionError,
            error: err.error,
            message: 'session refresh failed (network)',
          ));
          return;
      }
    }

    // 원래 요청 1회 재시도 (onRequest가 최신 토큰으로 Authorization을 다시 붙인다)
    try {
      final retryOptions = req.copyWith(
        extra: {...req.extra, retriedKey: true},
      );
      final response = await dio.fetch<dynamic>(retryOptions);
      handler.resolve(response);
    } on DioException catch (e) {
      handler.next(e);
    }
  }
}
