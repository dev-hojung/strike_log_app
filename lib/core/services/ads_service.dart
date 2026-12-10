import 'dart:async';
import 'dart:io' show Platform;

import 'package:app_tracking_transparency/app_tracking_transparency.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, kReleaseMode, visibleForTesting;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ad_policy.dart';

/// AdMob 광고 싱글톤 서비스 (전면 + 배너).
///
/// 사용 흐름:
/// 1. `main()`에서 `await AdsService.instance.initialize()` 호출
///    (세션 집계 → UMP 동의 → ATT(iOS) → SDK 초기화 순).
/// 2. 게임 시작 시(FrameEntryPage.initState) `preloadInterstitial()` 호출.
/// 3. 저장 성공 후 `maybeShowInterstitial()` 호출 — 정책 게이트([AdPolicy]) 통과 시에만
///    광고를 띄우고, 아니면 즉시 [onClose]. 광고가 준비 안 됐으면 **기다리지 않는다**.
///
/// 정책(업무 #18): 첫 세션 전면 광고 없음, 광고가 닫힌 뒤 최소 180초 간격.
/// debug/profile 빌드는 **항상 Google 테스트 광고 ID**를 쓴다.
class AdsService {
  AdsService._();
  static final AdsService instance = AdsService._();

  // ── 광고 단위 ID ─────────────────────────────────────────────
  // 실제 AdMob 전면 광고 단위 ID (release 전용, 이미 출시된 앱에서 사용 중)
  static const _releaseInterstitialAndroid =
      'ca-app-pub-2629679506425191/5874550886';
  static const _releaseInterstitialIos =
      'ca-app-pub-2629679506425191/1756589313';

  // 실제 배너 단위 ID (release 전용, 대표 생성 2026-12-01).
  // 비우면 release 빌드에서 배너를 띄우지 않는다(슬롯이 접힘).
  static const _releaseBannerAndroid = 'ca-app-pub-2629679506425191/1318192658';
  static const _releaseBannerIos = 'ca-app-pub-2629679506425191/5833646028';

  // Google 공식 테스트 ID
  static const _testInterstitialAndroid =
      'ca-app-pub-3940256099942544/1033173712';
  static const _testInterstitialIos = 'ca-app-pub-3940256099942544/4411468910';
  static const _testBannerAndroid = 'ca-app-pub-3940256099942544/6300978111';
  static const _testBannerIos = 'ca-app-pub-3940256099942544/2934735716';

  String get _interstitialAdUnitId => !kReleaseMode
      ? (Platform.isIOS ? _testInterstitialIos : _testInterstitialAndroid)
      : (Platform.isIOS
          ? _releaseInterstitialIos
          : _releaseInterstitialAndroid);

  /// 배너 단위 ID. 사용할 수 없으면 null.
  String? get bannerAdUnitId {
    if (!_initialized || !canRequestAds) return null;
    if (!Platform.isAndroid && !Platform.isIOS) return null;
    final id = !kReleaseMode
        ? (Platform.isIOS ? _testBannerIos : _testBannerAndroid)
        : (Platform.isIOS ? _releaseBannerIos : _releaseBannerAndroid);
    return id.isEmpty ? null : id;
  }

  /// 배너 슬롯을 미리 확보할지(초기화 전에도 판단 가능).
  /// release에서 실제 배너 ID가 비어 있으면 false → 레이아웃 변화 없음.
  bool get bannerPossible {
    if (!_envEnabled) return false;
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    if (!kReleaseMode) return true;
    return (Platform.isIOS ? _releaseBannerIos : _releaseBannerAndroid)
        .isNotEmpty;
  }

  /// SDK 초기화(동의 포함)가 끝나면 true. 배너 슬롯이 이걸 기다렸다가 로드한다.
  final Completer<void> _ready = Completer<void>();
  Future<void> get ready => _ready.future;

  bool _initialized = false;
  InterstitialAd? _loadedAd;
  bool _isLoading = false;

  /// UMP 동의 결과 광고 요청 가능 여부.
  bool canRequestAds = false;

  /// 정책 게이트. initialize 이전/실패 시 null → 전면 광고 없음(안전한 쪽).
  AdPolicy? policy;

  /// 광고 이벤트 로그(최근 50건). 디버그 진단 화면이 읽는다.
  final AdEventLog log = AdEventLog();

  /// .env의 ADS_ENABLED 토글 — 'true'일 때만 SDK 초기화·로드·표시.
  /// 미설정/false면 모든 광고 동작이 no-op (개발 중 에뮬레이터에서
  /// Play Services dynamite 충돌 회피용).
  /// dotenv가 초기화되지 않은 환경(위젯 테스트 등)에서는 `dotenv.env` 접근이
  /// NotInitializedError를 던지므로, 미초기화면 광고 비활성으로 간주한다.
  bool get _envEnabled =>
      dotenv.isInitialized &&
      dotenv.env['ADS_ENABLED']?.toLowerCase() == 'true';

  /// 세션 집계(콜드 스타트). 광고 활성 여부와 무관하게 main()에서 1회 호출.
  Future<void> initPolicy() async {
    if (policy != null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      policy = AdPolicy(prefs);
      await policy!.onColdStart();
    } catch (e) {
      debugPrint('[AdsService] AdPolicy init error: $e');
    }
  }

  /// 앱 생명주기 → 세션 판정(백그라운드 30분 이상이면 새 세션).
  void onAppPaused() => policy?.onBackground();
  void onAppResumed() => policy?.onForeground();

  /// MobileAds SDK 초기화. idempotent — 중복 호출 safe.
  /// ADS_ENABLED=true가 아니면 no-op으로 종료(개발 중 SDK 자체 로드를 막아
  /// dynamite 모듈 충돌·SIGKILL 회피).
  Future<void> initialize() async {
    if (_initialized) return;
    await initPolicy();
    if (!_envEnabled) {
      debugPrint('[AdsService] ADS_ENABLED=false — SDK init 스킵');
      return;
    }
    if (!Platform.isAndroid && !Platform.isIOS) {
      _initialized = true;
      return;
    }
    try {
      // EEA·영국: UMP 동의 절차가 끝난 뒤에만 광고를 요청한다.
      await _gatherConsent();
      // iOS: 광고 요청 전 ATT(앱 추적 투명성) 동의 요청.
      if (Platform.isIOS) {
        await _requestTrackingAuthorization();
      }
      await MobileAds.instance.initialize();
      _initialized = true;
      debugPrint(
          '[AdsService] MobileAds initialized (canRequestAds=$canRequestAds)');
    } catch (e) {
      debugPrint('[AdsService] initialize error: $e');
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  Future<void> _gatherConsent() async {
    final done = Completer<void>();
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      () {
        ConsentForm.loadAndShowConsentFormIfRequired((FormError? e) {
          if (!done.isCompleted) done.complete();
        });
      },
      (FormError e) {
        debugPrint('[AdsService] consent update error: ${e.message}');
        if (!done.isCompleted) done.complete();
      },
    );
    await done.future.timeout(const Duration(seconds: 15), onTimeout: () {});
    try {
      canRequestAds = await ConsentInformation.instance.canRequestAds();
    } catch (_) {
      canRequestAds = false;
    }
  }

  /// 설정의 "광고 개인정보 설정" 노출 여부(UMP 대상 지역).
  Future<bool> privacyOptionsRequired() async {
    if (!_initialized) return false;
    try {
      return await ConsentInformation.instance
              .getPrivacyOptionsRequirementStatus() ==
          PrivacyOptionsRequirementStatus.required;
    } catch (_) {
      return false;
    }
  }

  Future<void> showPrivacyOptions() async {
    final done = Completer<void>();
    ConsentForm.showPrivacyOptionsForm((FormError? e) {
      if (!done.isCompleted) done.complete();
    });
    await done.future;
    canRequestAds = await ConsentInformation.instance.canRequestAds();
  }

  /// iOS ATT 권한 요청. 미결정 상태일 때만 시스템 프롬프트 표시.
  /// 거부해도 광고는 표시되며(비개인화), 앱 동작엔 영향 없음.
  Future<void> _requestTrackingAuthorization() async {
    try {
      final status = await AppTrackingTransparency.trackingAuthorizationStatus;
      if (status == TrackingStatus.notDetermined) {
        await AppTrackingTransparency.requestTrackingAuthorization();
      }
    } catch (e) {
      debugPrint('[AdsService] ATT request error: $e');
    }
  }

  /// 전면 광고를 백그라운드로 미리 로드.
  /// 동시 다중 호출 방지: 로딩 중이거나 이미 로드된 광고가 있으면 skip.
  void preloadInterstitial() {
    if (!_envEnabled) return;
    if (!_initialized || !canRequestAds) return;
    if (!Platform.isAndroid && !Platform.isIOS) return;
    if (_isLoading || _loadedAd != null) return;
    _isLoading = true;
    final started = DateTime.now();
    log.log('ad_request', {'format': 'interstitial', 'placement': 'preload'});

    InterstitialAd.load(
      adUnitId: _interstitialAdUnitId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _loadedAd = ad;
          _isLoading = false;
          log.log('ad_loaded', {
            'format': 'interstitial',
            'placement': 'preload',
            'latency_ms': DateTime.now().difference(started).inMilliseconds,
          });
        },
        onAdFailedToLoad: (error) {
          _loadedAd = null;
          _isLoading = false;
          log.log('ad_load_failed', {
            'format': 'interstitial',
            'placement': 'preload',
            'error_code': error.code,
            'error_domain': error.domain,
          });
        },
      ),
    );
  }

  // 정책 게이트 이전의 건너뜀 사유 (#321). AdSkipReason enum은 Bounce Tower와
  // 같은 규격이라 건드리지 않고 문자열 상수로 둔다.
  static const skipExempt = 'exempt';
  static const skipNotInitialized = 'not_initialized';
  static const skipNoConsent = 'no_consent';

  /// 조기 반환 사유. 광고 비활성(ADS_ENABLED 아님)·Android/iOS 외 플랫폼은
  /// 개발·테스트 환경 소음이라 기록하지 않는다(null). 우선순위: 관리자 → 미초기화 → 동의 없음.
  @visibleForTesting
  static String? earlySkipReason({
    required bool supported,
    required bool isPlatformAdmin,
    required bool initialized,
    required bool canRequestAds,
  }) {
    if (!supported) return null;
    if (isPlatformAdmin) return skipExempt;
    if (!initialized) return skipNotInitialized;
    if (!canRequestAds) return skipNoConsent;
    return null;
  }

  /// 정책 게이트를 통과하면 전면 광고를 표시하고, 닫힌 뒤 [onClose]를 호출한다.
  ///
  /// - [isPlatformAdmin] == true면 광고 없이 즉시 [onClose].
  /// - 관리자·미초기화·동의 없음도 `ad_skipped`(`exempt`/`not_initialized`/
  ///   `no_consent`)로 기록한다(#321). 광고 비활성·미지원 플랫폼은 기록 안 함.
  /// - 첫 세션 / 쿨다운(180초) / 미로드면 **대기·스피너 없이** 즉시 [onClose]
  ///   (`ad_skipped` 기록, 미로드면 다음을 위해 preload).
  /// - 모든 예외는 silent fail — 광고 없이 [onClose] 호출 보장.
  Future<void> maybeShowInterstitial({
    required bool isPlatformAdmin,
    required void Function() onClose,
    String placement = 'game_save',
  }) async {
    final supported = _envEnabled && (Platform.isAndroid || Platform.isIOS);
    if (!supported || isPlatformAdmin || !_initialized || !canRequestAds) {
      final skip = earlySkipReason(
        supported: supported,
        isPlatformAdmin: isPlatformAdmin,
        initialized: _initialized,
        canRequestAds: canRequestAds,
      );
      if (skip != null) {
        log.log('ad_skipped', {
          'format': 'interstitial',
          'placement': placement,
          'reason': skip,
        });
      }
      onClose();
      return;
    }

    try {
      final p = policy;
      final ad = _loadedAd;
      final reason = p == null
          ? AdSkipReason.firstSession
          : await p.checkInterstitial(loaded: ad != null);
      if (reason != null || ad == null) {
        log.log('ad_skipped', {
          'format': 'interstitial',
          'placement': placement,
          'reason': (reason ?? AdSkipReason.notLoaded).code,
        });
        if (ad == null) preloadInterstitial();
        onClose();
        return;
      }
      await _showAd(ad, placement, onClose);
    } catch (e) {
      debugPrint('[AdsService] maybeShowInterstitial error: $e');
      onClose();
    }
  }

  /// 광고를 표시하고 닫힘/실패 시 [onClose]를 호출한다.
  /// 표시 후 다음 광고를 미리 로드한다.
  Future<void> _showAd(
      InterstitialAd ad, String placement, void Function() onClose) async {
    _loadedAd = null;

    final completer = Completer<void>();

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdImpression: (_) => log.log(
          'ad_impression', {'format': 'interstitial', 'placement': placement}),
      onAdDismissedFullScreenContent: (a) {
        a.dispose();
        policy?.recordFullscreenClosed();
        if (!completer.isCompleted) completer.complete();
      },
      onAdFailedToShowFullScreenContent: (a, error) {
        a.dispose();
        log.log('ad_show_failed', {
          'format': 'interstitial',
          'placement': placement,
          'error_code': error.code,
        });
        if (!completer.isCompleted) completer.complete();
      },
    );

    try {
      await ad.show();
    } catch (e) {
      debugPrint('[AdsService] ad.show() error: $e');
      ad.dispose();
      if (!completer.isCompleted) completer.complete();
    }

    await completer.future;
    onClose();
    // 다음 표시를 위해 미리 로드
    preloadInterstitial();
  }
}
