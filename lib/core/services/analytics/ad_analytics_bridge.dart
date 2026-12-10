import 'dart:async';

import 'analytics_service.dart';

/// 광고 내부 로그(`AdEventLog`) → Firebase Analytics 전송 다리 (업무 #321).
///
/// - 내부 이벤트 이름(`ad_impression` 등)은 진단 화면이 그대로 읽으므로 바꾸지 않고,
///   전송할 때만 `ad_slot_*`로 바꾼다. GA4가 AdMob에서 자동 수집하는 `ad_impression`과
///   섞이지 않게 하기 위해서다.
/// - 값은 아래 허용 코드만 보낸다. 목록 밖 문자열은 `other`, 범위 밖 숫자는 제거.
///   `error_domain`·`latency_ms`·오류 메시지·광고 단위 ID·사용자/클럽/방 ID는 보내지 않는다.
/// - [AnalyticsService.sanitize]가 2차로 한 번 더 걸러낸다.
/// - [forward]는 동기 함수다. 전송은 기다리지 않으며(unawaited), 실패는
///   [AnalyticsService.logEvent]가 삼킨다 → 광고·화면 흐름에 영향 없음.
class AdAnalyticsBridge {
  AdAnalyticsBridge(this._analytics);

  final AnalyticsService _analytics;

  static const String other = 'other';

  /// 내부 이름 → 전송 이름. 여기 없는 내부 이벤트는 보내지 않는다.
  static const Map<String, String> eventNames = {
    'ad_request': AnalyticsEvents.adSlotRequest,
    'ad_loaded': AnalyticsEvents.adSlotLoaded,
    'ad_load_failed': AnalyticsEvents.adSlotLoadFailed,
    'ad_impression': AnalyticsEvents.adSlotImpression,
    'ad_skipped': AnalyticsEvents.adSlotSkipped,
    'ad_show_failed': AnalyticsEvents.adSlotShowFailed,
  };

  static const Set<String> formats = {'banner', 'interstitial'};

  /// 내기방 생성/참여 시점 광고(구 placement)는 #320에서 제거돼 목록에 없다.
  /// #320이 빠진 빌드에서 그 값이 오면 `other`로 집계된다(다른 출처의 `other`는 없음).
  static const Set<String> placements = {
    'main_tab',
    'game_save',
    'preload',
  };

  /// `AdSkipReason.code` 3종 + `AdsService` 조기 반환 사유 3종.
  static const Set<String> reasons = {
    'first_session',
    'cooldown',
    'not_loaded',
    'no_consent',
    'not_initialized',
    'exempt',
  };

  static const int maxErrorCode = 99;

  /// 전송할 (이름, 파라미터). 보내지 않을 이벤트면 null.
  static (String, Map<String, Object>)? convert(
      String name, Map<String, Object> params) {
    final event = eventNames[name];
    if (event == null) return null;
    final out = <String, Object>{
      AnalyticsParams.format: _code(params['format'], formats),
      AnalyticsParams.placement: _code(params['placement'], placements),
    };
    if (event == AnalyticsEvents.adSlotSkipped) {
      out[AnalyticsParams.reason] = _code(params['reason'], reasons);
    }
    if (event == AnalyticsEvents.adSlotLoadFailed ||
        event == AnalyticsEvents.adSlotShowFailed) {
      final code = params['error_code'];
      if (code is int && code >= 0 && code <= maxErrorCode) {
        out[AnalyticsParams.errorCode] = code;
      }
    }
    return (event, out);
  }

  static String _code(Object? v, Set<String> allowed) =>
      v is String && allowed.contains(v) ? v : other;

  /// `AdEventLog.sink`에 연결한다.
  void forward(String name, Map<String, Object> params) {
    final converted = convert(name, params);
    if (converted == null) return;
    unawaited(_analytics.logEvent(converted.$1, converted.$2));
  }
}
