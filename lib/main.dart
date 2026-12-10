import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/services/ads_service.dart';
import 'core/services/analytics/ad_analytics_bridge.dart';
import 'core/services/analytics/analytics_service.dart';
import 'core/services/api_client.dart';
import 'core/services/app_logger.dart';
import 'core/services/auth_session.dart';
import 'core/services/auth_token_storage.dart';
import 'core/services/fcm_service.dart';
import 'core/services/pending_join_requests_service.dart';
import 'core/services/session_manager.dart';
import 'core/services/unread_notifications_service.dart';
import 'core/services/user_profile_cache.dart';
import 'core/services/version_gate.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/main_container.dart';
import 'features/auth/presentation/pages/login_page.dart';
import 'features/badges/data/services/badges_api_service.dart';
import 'features/force_update/force_update_page.dart';
import 'features/inquiry/presentation/widgets/trial_expired_dialog.dart';

/// 앱 전역 RouteObserver.
/// MainContainer가 RouteAware로 구독해, 다른 라우트가 pop되어 다시 top이 될 때마다
/// 홈 대시보드/기록 캐시를 무효화하고 리프레시한다.
///
/// 제네릭을 `PageRoute<dynamic>`으로 두어 MaterialPageRoute/CupertinoPageRoute 모두 매칭되도록 함.
/// (iOS에서 `MaterialPageRoute<dynamic>`이 `ModalRoute<void>`로는 `is R` 체크를 통과하지 못해
///  didPopNext가 호출되지 않던 문제 대응)
final RouteObserver<PageRoute<dynamic>> appRouteObserver =
    RouteObserver<PageRoute<dynamic>>();

/// 전역 Navigator 키.
/// context 없이 푸시 알림 탭 이벤트에서 라우팅하기 위해 사용.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

void main() async {
  // Flutter 엔진 초기화 보장 (비동기 처리 시 필수)
  WidgetsFlutterBinding.ensureInitialized();

  // google_fonts 패키지가 런타임에 폰트를 다운로드하지 않도록 차단.
  // `assets/google_fonts/`에 번들된 .ttf만 사용한다.
  // (첫 실행 시 폰트가 시스템 폰트 → Lexend로 깜빡이며 바뀌는 현상 방지)
  GoogleFonts.config.allowRuntimeFetching = false;

  // 환경변수(.env) 로드. 애셋 누락 등으로 실패해도 앱이 죽지 않도록 방어.
  try {
    await dotenv.load(fileName: ".env");
  } catch (e) {
    debugPrint('[main] .env load failed: $e');
  }

  // 한국어 로케일 데이터 초기화. DateFormat(..., 'ko_KR') 호출 전 필수.
  await initializeDateFormatting('ko_KR');

  // 인증 토큰을 메모리로 미리 로드 (Dio 인터셉터가 동기 접근)
  await AuthTokenStorage.init();
  // 프로필 캐시를 메모리로 미리 로드 (페이지 initState에서 동기 접근)
  await UserProfileCache.init();
  // AdMob SDK는 first frame 이후 비동기 초기화 (_BowlingAppState.initState).
  // 부팅 단계에서 await하면 Play Services의 ads.dynamite 모듈 첫 로드 시
  // "Module config changed → SIGKILL"로 앱이 죽는 사례가 있음. 첫 프레임 이후
  // 로 미루면 그 충돌이 앱 부팅 흐름에 영향을 안 줌.

  // 세션이 진짜로 끝났을 때(refresh 거부·재시도 401) 강제 로그아웃 후 로그인 화면으로 이동.
  // #124: access 만료 401은 ApiClient 인터셉터가 refresh로 먼저 처리하므로 여기까지 오지 않는다.
  ApiClient.onUnauthorized = () async {
    await SessionManager.clearAll();
    // 이미 로그인 화면이면 다시 push하지 않는다 (이중 렌더 방지).
    if (LoginPage.isActive) return;
    final nav = appNavigatorKey.currentState;
    nav?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (_) => false,
    );
  };

  // 403 + club_trial_expired 수신 시 TrialExpiredDialog 표시
  ApiClient.onClubTrialExpired = () {
    final context = appNavigatorKey.currentContext;
    if (context != null) {
      TrialExpiredDialog.show(context);
    }
  };

  final sentryDsn = dotenv.env['SENTRY_DSN'];
  Future<void> runAppWithSentry() async {
    // 1) 자동 로그인 판정. AuthTokenStorage는 init()에서 이미 메모리로 로드된 상태.
    //    저장된 JWT + user_id가 둘 다 있으면 MainContainer로 직접 진입.
    //    (서버 401이 떨어지면 ApiClient.onUnauthorized 콜백이 SessionManager.clearAll → LoginPage push)
    Widget? autoLoginHome;
    String? autoUserId;
    final storedToken = AuthTokenStorage.current;
    if (storedToken != null && storedToken.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getString('user_id');
      if (userId != null && userId.isNotEmpty) {
        autoLoginHome = const MainContainer();
        autoUserId = userId;
      }
    }

    // 1-1) 최소 지원 버전 확인 (#174). Firebase 초기화와 동시에 돌린다(상한 2초).
    //      실패·시간 초과·이상한 값이면 allowed(fail-open)라 앱 진입을 막지 않는다.
    final versionFuture = VersionGate.instance.check();

    // 2) Firebase 기본 초기화. FCM 권한 요청은 ATT보다 먼저 뜨지 않도록
    // 첫 화면 렌더링 후 AdsService 초기화가 끝난 뒤 실행한다.
    try {
      await Firebase.initializeApp();
    } catch (e, st) {
      debugPrint('[Firebase] init skipped: $e');
      debugPrintStack(stackTrace: st, label: 'Firebase init');
    }
    // 퍼널 계측(업무 #42). Firebase 실패 시 내부에서 no-op으로 남는다.
    await AnalyticsService.instance.init();
    // 광고 지점별 운영 계측(#321): 내부 광고 로그를 허용 코드값만 Analytics로 보낸다.
    AdsService.instance.log.sink =
        AdAnalyticsBridge(AnalyticsService.instance).forward;

    final versionResult = await versionFuture;

    runApp(BowlingApp(
      initialHome: autoLoginHome,
      initialUserId: autoUserId,
      forceUpdate: versionResult.isBlocked ? versionResult : null,
    ));
  }

  if (sentryDsn != null && sentryDsn.isNotEmpty) {
    await SentryFlutter.init(
      (options) {
        options.dsn = sentryDsn;
        // 개발 환경은 전송 비율 낮추고, 릴리즈에서 풀로 수집.
        options.tracesSampleRate = kReleaseMode ? 1.0 : 0.2;
        options.environment = kReleaseMode ? 'production' : 'development';
      },
      appRunner: runAppWithSentry,
    );
  } else {
    await runAppWithSentry();
  }
}

/// 플러터 볼링 앱의 진입점입니다.
///
/// [MaterialApp]을 설정하고, 테마 및 라우팅을 관리합니다.
/// 저장된 JWT + user_id가 모두 유효하면 [MainContainer]로 자동 진입, 아니면 [LoginPage].
class BowlingApp extends StatefulWidget {
  const BowlingApp({
    super.key,
    this.initialHome,
    this.initialUserId,
    this.forceUpdate,
    this.versionGate,
  });

  /// 앱 시작 시 표시할 첫 화면. null이면 [LoginPage] (자동 로그인 미해당).
  final Widget? initialHome;

  /// 자동 로그인된 사용자 ID. 있으면 FCM 토큰/카운트 동기화를 이어서 수행한다.
  final String? initialUserId;

  /// 시작 시 최소 지원 버전 확인에서 차단(blocked)됐으면 그 결과 (#174).
  /// null이 아니면 첫 화면이 [ForceUpdatePage]이고, 광고·FCM·세션 갱신 등을 시작하지 않는다.
  final VersionGateResult? forceUpdate;

  /// 테스트용 주입. null이면 [VersionGate.instance].
  final VersionGate? versionGate;

  @override
  State<BowlingApp> createState() => _BowlingAppState();
}

class _BowlingAppState extends State<BowlingApp> with WidgetsBindingObserver {
  bool _postFrameServicesStarted = false;

  /// 강제 업데이트 화면이 떠 있는 상태 (#174).
  late bool _blocked = widget.forceUpdate != null;
  bool _versionChecking = false;

  VersionGate get _gate => widget.versionGate ?? VersionGate.instance;

  Widget get _normalHome => widget.initialHome ?? const LoginPage();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // #174: 차단 상태면 세션 갱신·광고·FCM 등 어떤 후속 서비스도 시작하지 않는다.
    if (_blocked) return;
    // #124: 자동 로그인이면 레거시 토큰 1회 전환 → access 선제 갱신.
    // await하지 않는다(첫 프레임을 막지 않음). 오프라인이면 아무 것도 하지 않는다.
    if (widget.initialUserId != null) {
      unawaited(AuthSession.instance.onAppForeground());
    }
    // 첫 프레임 이후 잠깐 늦춰 AdMob SDK init. iOS ATT 시스템 프롬프트가
    // 앱 active 직후 너무 이른 타이밍에 누락되는 것을 피한다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final lifecycleState = WidgetsBinding.instance.lifecycleState;
      debugPrint('[main] post-frame lifecycle: $lifecycleState');
      if (lifecycleState == null ||
          lifecycleState == AppLifecycleState.resumed) {
        _startPostFrameServices();
      }
    });
  }

  void _startPostFrameServices() {
    if (_blocked || _postFrameServicesStarted) return;
    _postFrameServicesStarted = true;
    unawaited(_initializePostFrameServices());
  }

  Future<void> _initializePostFrameServices() async {
    await Future<void>.delayed(const Duration(seconds: 1));
    await AdsService.instance.initialize();
    await FcmService.instance.init();

    final autoUserId = widget.initialUserId;
    if (autoUserId == null) return;

    unawaited(FcmService.instance.syncTokenToServer(autoUserId));
    unawaited(UnreadNotificationsService.instance.refresh());
    unawaited(PendingJoinRequestsService.instance.refresh());
    // 앱 접속 출석 체크. 실패는 사용자 흐름을 막지 않도록 silent.
    unawaited(BadgesApiService().checkIn().catchError(
          (e) => AppLogger.info('checkIn failed(resume): $e'),
        ));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 복귀 시 최소 지원 버전 재확인 (#174, PRD 3-4).
  /// - 강제 화면에서 복귀: 항상 확인 → allowed면 정상 첫 화면으로 교체 + 미뤘던 서비스 시작.
  /// - 일반 화면에서 복귀: 마지막 확인 후 1시간이 지났을 때만 확인 → blocked면 강제 화면으로 교체.
  /// - 오류·시간 초과는 현재 상태를 유지한다.
  Future<void> _recheckVersionOnResume() async {
    if (_versionChecking) return;
    if (!_blocked && !_gate.shouldRecheckOnResume()) return;
    _versionChecking = true;
    try {
      final result = await _gate.check();
      if (!mounted) return;
      final nav = appNavigatorKey.currentState;
      if (_blocked) {
        if (result.status == VersionGateStatus.allowed &&
            result.reason == VersionGateReason.checked) {
          _blocked = false;
          nav?.pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => _normalHome),
            (_) => false,
          );
          if (widget.initialUserId != null) {
            unawaited(AuthSession.instance.onAppForeground());
          }
          _startPostFrameServices();
        }
      } else if (result.isBlocked && !ForceUpdatePage.isActive) {
        _blocked = true;
        nav?.pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (_) => ForceUpdatePage(
              version: result.version,
              currentBuild: result.currentBuild,
              minBuild: result.minBuild,
            ),
          ),
          (_) => false,
        );
      }
    } finally {
      _versionChecking = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_recheckVersionOnResume());
    }
    // #174: 강제 화면이 떠 있는 동안에는 광고·세션·FCM 처리를 하지 않는다.
    if (_blocked) return;
    // 광고 세션 판정: 백그라운드 30분 이상 후 복귀면 새 세션(AdPolicy).
    if (state == AppLifecycleState.paused) {
      AdsService.instance.onAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      AdsService.instance.onAppResumed();
    }
    if (state == AppLifecycleState.resumed) {
      _startPostFrameServices();
    }
    // 백그라운드 → 포어그라운드 복귀 시점에 FCM 토큰 재검증.
    // 사용자가 OS 설정에서 권한을 늦게 켰거나 등록 시도가 누적 실패한 경우 자동 복구.
    if (state == AppLifecycleState.resumed) {
      // #124: 복귀 시 세션 갱신을 먼저 걸어 둔다(single-flight라 중복 호출 안전).
      unawaited(AuthSession.instance.onAppForeground());
      FcmService.instance.reverifyTokenRegistration();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Bowling',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.dark,
      locale: const Locale('ko'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ko'), Locale('en')],
      home: widget.forceUpdate != null
          ? ForceUpdatePage(
              version: widget.forceUpdate!.version,
              currentBuild: widget.forceUpdate!.currentBuild,
              minBuild: widget.forceUpdate!.minBuild,
            )
          : _normalHome,
      navigatorKey: appNavigatorKey,
      navigatorObservers: [appRouteObserver],
    );
  }
}
