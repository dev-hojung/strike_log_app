import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart' show debugPrint, kReleaseMode;

/// 퍼널 이벤트 이름 (업무 #42 PRD 4-2).
abstract class AnalyticsEvents {
  static const signUp = 'sign_up';
  static const login = 'login';
  static const gameStart = 'game_start';
  static const gameComplete = 'game_complete';
  /// 클럽 생성 **확정** (관리자 승인 후 `/groups/me`에 내가 클럽장인 클럽이 새로 보일 때).
  static const clubCreate = 'club_create';

  /// 클럽 가입 **확정** (운영진 승인 또는 코드 즉시 가입 후 `/groups/me`에 새 클럽이 보일 때).
  static const clubJoin = 'club_join';

  /// 클럽 생성 **신청** 성공. 확정 지표(`club_create`)와 섞어 쓰지 않는다.
  static const clubCreateRequest = 'club_create_request';

  /// 클럽 가입 **신청** 성공. 확정 지표(`club_join`)와 섞어 쓰지 않는다.
  static const clubJoinRequest = 'club_join_request';
  static const repeatRecord7d = 'repeat_record_7d';

  /// 세션 갱신 결과 (#124). result: success | rejected | transient
  static const authRefresh = 'auth_refresh';

  /// 레거시(7일) 토큰 → refresh 세션 1회 전환 (#124).
  /// result: success | expired | conflict | transient
  static const authLegacyUpgrade = 'auth_legacy_upgrade';

  /// 사용자가 누르지 않은 강제 로그아웃 (#124).
  /// reason: refresh_rejected | no_refresh | retry_401
  static const authForcedLogout = 'auth_forced_logout';

  /// 강제 업데이트 화면 노출 (#174). current_build, min_build (숫자 문자열)
  static const forceUpdateShown = 'force_update_shown';

  /// 강제 업데이트 화면의 업데이트 버튼 탭 (#174).
  static const forceUpdateStoreTap = 'force_update_store_tap';

  // ── 광고 지점별 운영 계측 (#321) ─────────────────────────────
  // AdMob 연동 시 GA4가 자동 수집하는 `ad_impression`과 섞이지 않도록
  // `ad_slot_` 접두어를 쓴다. 변환은 `AdAnalyticsBridge`가 한다.
  static const adSlotRequest = 'ad_slot_request';
  static const adSlotLoaded = 'ad_slot_loaded';
  static const adSlotLoadFailed = 'ad_slot_load_failed';
  static const adSlotImpression = 'ad_slot_impression';
  static const adSlotSkipped = 'ad_slot_skipped';
  static const adSlotShowFailed = 'ad_slot_show_failed';
}

/// 이벤트 파라미터 이름.
abstract class AnalyticsParams {
  static const method = 'method';
  static const mode = 'mode';
  static const isFirst = 'is_first';
  static const inputDurationBucket = 'input_duration_bucket';
  static const via = 'via';
  static const daysSinceFirst = 'days_since_first';
  static const result = 'result';
  static const reason = 'reason';
  static const currentBuild = 'current_build';
  static const minBuild = 'min_build';
  static const format = 'format';
  static const placement = 'placement';
  static const errorCode = 'error_code';
}

/// 사용자 속성 이름.
abstract class AnalyticsUserProps {
  static const hasClub = 'has_club';
}

/// 화면 이름 (screen_view). 여기 없는 이름은 전송하지 않는다.
abstract class AnalyticsScreens {
  static const login = 'login';
  static const signUp = 'sign_up';
  static const home = 'home';
  static const gameHistory = 'game_history';
  static const clubList = 'club_list';
  static const profile = 'profile';
  static const gameMode = 'game_mode';
  static const gameInput = 'game_input';
  static const clubLive = 'club_live';
  static const gameResult = 'game_result';
  static const clubGameResult = 'club_game_result';
  static const stats = 'stats';
  static const clubCreate = 'club_create';
  static const clubExplore = 'club_explore';
  static const clubJoinRequest = 'club_join_request';
  static const clubJoinCode = 'club_join_code';

  static const all = <String>{
    login, signUp, home, gameHistory, clubList, profile, gameMode,
    gameInput, clubLive, gameResult, clubGameResult, stats, clubCreate,
    clubExplore, clubJoinRequest, clubJoinCode,
  };

  /// MainContainer 탭 인덱스 → 화면 이름.
  static const mainTabs = <String>[home, gameHistory, clubList, profile];
}

/// 실제 전송 대상. 테스트에서는 가짜 구현을 주입한다.
abstract class AnalyticsBackend {
  Future<void> logEvent(String name, Map<String, Object> params);
  Future<void> setUserProperty(String name, String value);
  Future<void> logScreenView(String screenName);
}

class FirebaseAnalyticsBackend implements AnalyticsBackend {
  FirebaseAnalyticsBackend(this._fa);
  final FirebaseAnalytics _fa;

  @override
  Future<void> logEvent(String name, Map<String, Object> params) =>
      _fa.logEvent(name: name, parameters: params.isEmpty ? null : params);

  @override
  Future<void> setUserProperty(String name, String value) =>
      _fa.setUserProperty(name: name, value: value);

  @override
  Future<void> logScreenView(String screenName) =>
      _fa.logScreenView(screenName: screenName, screenClass: screenName);
}

/// 퍼널 계측 진입점 (업무 #42).
///
/// 개인정보 가드
/// - 이벤트·파라미터·사용자 속성은 **허용 목록에 있는 것만** 보낸다.
/// - 문자열 값은 짧은 코드값(`[a-z0-9_<+-]`, 20자 이하)만 허용 → 이메일·닉네임·
///   클럽명 같은 자유 텍스트는 구조적으로 들어갈 수 없다.
/// - 숫자 값은 [numericRanges]에 있는 키만, 정해진 범위 안에서 허용
///   (`days_since_first` 0~7, `error_code` 0~99) → 점수·ID는 보낼 수 없다.
/// - `setUserId`는 호출하지 않는다 (이 클래스에 해당 API가 없다).
///
/// 모든 호출은 실패해도 앱 흐름에 영향을 주지 않는다(silent).
class AnalyticsService {
  AnalyticsService._();
  static final AnalyticsService instance = AnalyticsService._();

  /// 테스트용 인스턴스.
  factory AnalyticsService.forTest(AnalyticsBackend backend) =>
      AnalyticsService._()..backend = backend;

  /// null이면 no-op (Firebase 미초기화·위젯 테스트 등).
  AnalyticsBackend? backend;

  /// debug/profile 빌드는 기본 수집 끔. QA가 DebugView로 확인할 때만
  /// `--dart-define=ANALYTICS_DEBUG=true`로 켠다 (운영 데이터와 분리).
  static const bool _debugOptIn = bool.fromEnvironment('ANALYTICS_DEBUG');
  static bool get collectionEnabled => kReleaseMode || _debugOptIn;

  static const Map<String, Set<String>> allowedParams = {
    AnalyticsEvents.signUp: {AnalyticsParams.method},
    AnalyticsEvents.login: {AnalyticsParams.method},
    AnalyticsEvents.gameStart: {AnalyticsParams.mode, AnalyticsParams.isFirst},
    AnalyticsEvents.gameComplete: {
      AnalyticsParams.mode,
      AnalyticsParams.isFirst,
      AnalyticsParams.inputDurationBucket,
    },
    AnalyticsEvents.clubCreate: {},
    AnalyticsEvents.clubCreateRequest: {},
    AnalyticsEvents.clubJoin: {AnalyticsParams.via},
    AnalyticsEvents.clubJoinRequest: {AnalyticsParams.via},
    AnalyticsEvents.repeatRecord7d: {AnalyticsParams.daysSinceFirst},
    AnalyticsEvents.authRefresh: {AnalyticsParams.result},
    AnalyticsEvents.authLegacyUpgrade: {AnalyticsParams.result},
    AnalyticsEvents.authForcedLogout: {AnalyticsParams.reason},
    AnalyticsEvents.forceUpdateShown: {
      AnalyticsParams.currentBuild,
      AnalyticsParams.minBuild,
    },
    AnalyticsEvents.forceUpdateStoreTap: {},
    AnalyticsEvents.adSlotRequest: {
      AnalyticsParams.format,
      AnalyticsParams.placement,
    },
    AnalyticsEvents.adSlotLoaded: {
      AnalyticsParams.format,
      AnalyticsParams.placement,
    },
    AnalyticsEvents.adSlotLoadFailed: {
      AnalyticsParams.format,
      AnalyticsParams.placement,
      AnalyticsParams.errorCode,
    },
    AnalyticsEvents.adSlotImpression: {
      AnalyticsParams.format,
      AnalyticsParams.placement,
    },
    AnalyticsEvents.adSlotSkipped: {
      AnalyticsParams.format,
      AnalyticsParams.placement,
      AnalyticsParams.reason,
    },
    AnalyticsEvents.adSlotShowFailed: {
      AnalyticsParams.format,
      AnalyticsParams.placement,
      AnalyticsParams.errorCode,
    },
  };

  static const Set<String> allowedUserProps = {AnalyticsUserProps.hasClub};
  /// 숫자로 허용하는 파라미터와 허용 범위(양 끝 포함). 여기 없는 키는 숫자를 받지 않는다.
  static const Map<String, (int, int)> numericRanges = {
    AnalyticsParams.daysSinceFirst: (0, 7),
    AnalyticsParams.errorCode: (0, 99), // AdMob 오류 코드
  };
  static final RegExp _codeValue = RegExp(r'^[a-z0-9_<+\-]{1,20}$');

  /// 앱 시작 시 1회. Firebase.initializeApp() 이후에 호출.
  Future<void> init() async {
    try {
      final fa = FirebaseAnalytics.instance;
      await fa.setAnalyticsCollectionEnabled(collectionEnabled);
      backend = FirebaseAnalyticsBackend(fa);
    } catch (e) {
      debugPrint('[Analytics] init skipped: $e');
      backend = null;
    }
  }

  /// 허용 목록 검사를 통과한 파라미터만 남긴다. 이벤트 자체가 허용되지 않으면 null.
  static Map<String, Object>? sanitize(
      String event, Map<String, Object> params) {
    final allowed = allowedParams[event];
    if (allowed == null) return null;
    final out = <String, Object>{};
    params.forEach((k, v) {
      if (!allowed.contains(k)) return;
      final range = numericRanges[k];
      if (range != null) {
        if (v is int && v >= range.$1 && v <= range.$2) out[k] = v;
        return;
      }
      if (v is String && _codeValue.hasMatch(v)) out[k] = v;
    });
    return out;
  }

  Future<void> logEvent(String event,
      [Map<String, Object> params = const {}]) async {
    final b = backend;
    if (b == null) return;
    final clean = sanitize(event, params);
    if (clean == null) {
      debugPrint('[Analytics] blocked event: $event');
      return;
    }
    // QA용: debug/profile 빌드에서 '실제로 전송되는(가드 통과 후)' 페이로드를 콘솔에 남긴다.
    // DebugView 없이도 `flutter run` 로그로 이벤트명·파라미터를 확인할 수 있다.
    if (!kReleaseMode) debugPrint('[Analytics] event $event $clean');
    try {
      await b.logEvent(event, clean);
    } catch (e) {
      debugPrint('[Analytics] logEvent error: $e');
    }
  }

  Future<void> setUserProperty(String name, String value) async {
    final b = backend;
    if (b == null) return;
    if (!allowedUserProps.contains(name) || !_codeValue.hasMatch(value)) {
      return;
    }
    if (!kReleaseMode) debugPrint('[Analytics] user_property $name=$value');
    try {
      await b.setUserProperty(name, value);
    } catch (e) {
      debugPrint('[Analytics] setUserProperty error: $e');
    }
  }

  Future<void> logScreen(String screenName) async {
    final b = backend;
    if (b == null || !AnalyticsScreens.all.contains(screenName)) return;
    if (!kReleaseMode) debugPrint('[Analytics] screen_view $screenName');
    try {
      await b.logScreenView(screenName);
    } catch (e) {
      debugPrint('[Analytics] logScreen error: $e');
    }
  }

  Future<void> setHasClub(bool hasClub) =>
      setUserProperty(AnalyticsUserProps.hasClub, hasClub ? 'yes' : 'no');
}

/// 게임 입력 소요 시간 → 구간 문자열.
String inputDurationBucket(Duration d) {
  if (d < const Duration(minutes: 3)) return '<3m';
  if (d < const Duration(minutes: 10)) return '3-10m';
  if (d < const Duration(minutes: 30)) return '10-30m';
  return '30m+';
}
