import 'package:flutter_bowling/core/services/ad_policy.dart';
import 'package:flutter_bowling/core/services/ads_service.dart';
import 'package:flutter_bowling/core/services/analytics/ad_analytics_bridge.dart';
import 'package:flutter_bowling/core/services/analytics/analytics_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBackend implements AnalyticsBackend {
  final events = <(String, Map<String, Object>)>[];
  bool fail = false;

  @override
  Future<void> logEvent(String name, Map<String, Object> params) async {
    if (fail) throw StateError('backend down');
    events.add((name, Map.of(params)));
  }

  /// 이벤트를 [이름, 파라미터] 리스트로 (matcher 깊은 비교용).
  List<List<Object>> get flat => [
        for (final e in events) [e.$1, e.$2]
      ];

  @override
  Future<void> setUserProperty(String name, String value) async {}

  @override
  Future<void> logScreenView(String screenName) async {}
}

/// unawaited 전송이 끝나도록 마이크로태스크를 비운다.
Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  late _FakeBackend backend;
  late AdEventLog log;

  setUp(() {
    backend = _FakeBackend();
    log = AdEventLog()
      ..sink = AdAnalyticsBridge(AnalyticsService.forTest(backend)).forward;
  });

  group('지점별 전송 (AC1~AC3, AC5)', () {
    test('전면 game_save 노출 → ad_slot_impression 1건', () async {
      log.log('ad_impression',
          {'format': 'interstitial', 'placement': 'game_save'});
      await _flush();
      expect(backend.flat, [
        [
          'ad_slot_impression',
          <String, Object>{'format': 'interstitial', 'placement': 'game_save'}
        ],
      ]);
    });

    test('전면 game_save·preload·배너 main_tab이 서로 섞이지 않는다', () async {
      log.log('ad_impression',
          {'format': 'interstitial', 'placement': 'game_save'});
      log.log('ad_impression', {'format': 'banner', 'placement': 'main_tab'});
      log.log('ad_loaded', {'format': 'interstitial', 'placement': 'preload'});
      await _flush();
      expect(backend.events.map((e) => (e.$2['format'], e.$2['placement'])), [
        ('interstitial', 'game_save'),
        ('banner', 'main_tab'),
        ('interstitial', 'preload'),
      ]);
    });

    test('#320에서 제거된 구 내기방 placement가 오면 other로 분리 집계된다', () async {
      const legacy = 'bet_' 'start'; // #320 소스 검사(lib/ 대상)와 무관한 테스트 값
      log.log('ad_impression', {'format': 'interstitial', 'placement': legacy});
      await _flush();
      expect(backend.events.single.$2['placement'], 'other');
    });

    test('배너 main_tab 요청·로드·노출·실패 (latency_ms·error_domain 제거)', () async {
      log.log('ad_request', {'format': 'banner', 'placement': 'main_tab'});
      log.log('ad_loaded',
          {'format': 'banner', 'placement': 'main_tab', 'latency_ms': 812});
      log.log('ad_impression', {'format': 'banner', 'placement': 'main_tab'});
      log.log('ad_load_failed', {
        'format': 'banner',
        'placement': 'main_tab',
        'error_code': 3,
        'error_domain': 'com.google.android.gms.ads',
      });
      await _flush();
      expect(backend.flat, [
        [
          'ad_slot_request',
          <String, Object>{'format': 'banner', 'placement': 'main_tab'}
        ],
        [
          'ad_slot_loaded',
          <String, Object>{'format': 'banner', 'placement': 'main_tab'}
        ],
        [
          'ad_slot_impression',
          <String, Object>{'format': 'banner', 'placement': 'main_tab'}
        ],
        [
          'ad_slot_load_failed',
          <String, Object>{
            'format': 'banner',
            'placement': 'main_tab',
            'error_code': 3
          }
        ],
      ]);
    });

    test('건너뜀 사유 6종이 그대로 전송된다', () async {
      final codes = [
        ...AdSkipReason.values.map((r) => r.code),
        AdsService.skipExempt,
        AdsService.skipNotInitialized,
        AdsService.skipNoConsent,
      ];
      for (final c in codes) {
        log.log('ad_skipped',
            {'format': 'interstitial', 'placement': 'game_save', 'reason': c});
      }
      await _flush();
      expect(backend.events.map((e) => e.$1), everyElement('ad_slot_skipped'));
      expect(backend.events.map((e) => e.$2['reason']), codes);
      expect(backend.events.map((e) => e.$2['placement']),
          everyElement('game_save'));
    });

    test('전면 preload 요청·표시 실패', () async {
      log.log('ad_request', {'format': 'interstitial', 'placement': 'preload'});
      log.log('ad_show_failed', {
        'format': 'interstitial',
        'placement': 'game_save',
        'error_code': 1
      });
      await _flush();
      expect(backend.flat, [
        [
          'ad_slot_request',
          <String, Object>{'format': 'interstitial', 'placement': 'preload'}
        ],
        [
          'ad_slot_show_failed',
          <String, Object>{
            'format': 'interstitial',
            'placement': 'game_save',
            'error_code': 1
          }
        ],
      ]);
    });
  });

  group('중복 없음 (AC4)', () {
    test('내부 로그 1건 = sink 1회 = 전송 1건', () async {
      var calls = 0;
      final bridge = AdAnalyticsBridge(AnalyticsService.forTest(backend));
      log.sink = (n, p) {
        calls++;
        bridge.forward(n, p);
      };
      log.log('ad_impression',
          {'format': 'interstitial', 'placement': 'game_save'});
      await _flush();
      expect(calls, 1);
      expect(backend.events, hasLength(1));
      expect(log.events, hasLength(1));
    });
  });

  group('허용값 가드 (AC7)', () {
    test('목록 밖 문자열은 other, 자유 텍스트·ID는 전송되지 않는다', () async {
      log.log('ad_skipped', {
        'format': 'rewarded',
        'placement': 'club 42 room',
        'reason': 'user@example.com',
        'user_id': '12',
        'ad_unit_id': 'ca-app-pub-3940256099942544/1033173712',
        'message': 'No fill',
      });
      await _flush();
      expect(backend.events.single.$2,
          {'format': 'other', 'placement': 'other', 'reason': 'other'});
    });

    test('error_code는 0~99 정수만', () async {
      for (final c in <Object>[-1, 100, 101, '3', 3.0, 0, 99]) {
        log.log('ad_load_failed', {
          'format': 'interstitial',
          'placement': 'preload',
          'error_code': c
        });
      }
      await _flush();
      expect(backend.events.map((e) => e.$2['error_code']),
          [null, null, null, null, null, 0, 99]);
    });

    test('변환표에 없는 내부 이벤트는 보내지 않는다', () async {
      log.log('ad_clicked', {'format': 'banner', 'placement': 'main_tab'});
      log.log('ad_impression', {'format': 'banner', 'placement': 'main_tab'});
      await _flush();
      expect(backend.events.map((e) => e.$1), ['ad_slot_impression']);
    });

    test('내부 이름(ad_impression)은 Analytics 허용 목록에 없다 (GA4 자동 이벤트와 분리)', () {
      expect(AnalyticsService.sanitize('ad_impression', const {}), isNull);
      expect(
          AdAnalyticsBridge.eventNames.values
              .every((n) => n.startsWith('ad_slot_') && n.length <= 40),
          isTrue);
    });

    test('sanitize 2차 가드도 ad_slot_* 범위를 지킨다', () {
      expect(
          AnalyticsService.sanitize(AnalyticsEvents.adSlotShowFailed, {
            'format': 'interstitial',
            'placement': 'game_save',
            'error_code': 500,
            'error_domain': 'x',
            'latency_ms': 10,
          }),
          {'format': 'interstitial', 'placement': 'game_save'});
    });
  });

  group('기존 숫자 가드 유지 (AC8)', () {
    test('days_since_first는 여전히 0~7, error_code 범위가 섞이지 않는다', () {
      expect(
          AnalyticsService.sanitize(
              AnalyticsEvents.repeatRecord7d, {'days_since_first': 8}),
          isEmpty);
      expect(
          AnalyticsService.sanitize(
              AnalyticsEvents.repeatRecord7d, {'days_since_first': 7}),
          {'days_since_first': 7});
      // error_code는 퍼널 이벤트에서 허용되지 않는다.
      expect(
          AnalyticsService.sanitize(
              AnalyticsEvents.gameComplete, {'error_code': 3}),
          isEmpty);
    });
  });

  group('실패 격리 (AC9)', () {
    test('backend 실패해도 예외가 새지 않고 로그는 남는다', () async {
      backend.fail = true;
      log.log('ad_impression',
          {'format': 'interstitial', 'placement': 'game_save'});
      await _flush();
      expect(log.events, hasLength(1));
      expect(backend.events, isEmpty);
    });

    test('sink가 던져도 AdEventLog.log는 정상 반환', () {
      log.sink = (_, __) => throw StateError('boom');
      expect(
          () => log.log(
              'ad_impression', {'format': 'banner', 'placement': 'main_tab'}),
          returnsNormally);
      expect(log.events, hasLength(1));
    });

    test('Analytics 미초기화(backend null)면 아무 일도 없다', () async {
      final off = AnalyticsService.forTest(backend)..backend = null;
      AdAnalyticsBridge(off).forward(
          'ad_impression', {'format': 'banner', 'placement': 'main_tab'});
      await _flush();
      expect(backend.events, isEmpty);
    });
  });

  group('조기 건너뜀 사유 (AC6)', () {
    String? r({
      bool supported = true,
      bool admin = false,
      bool init = true,
      bool consent = true,
    }) =>
        AdsService.earlySkipReason(
          supported: supported,
          isPlatformAdmin: admin,
          initialized: init,
          canRequestAds: consent,
        );

    test('관리자 → exempt, 미초기화 → not_initialized, 동의 없음 → no_consent', () {
      expect(r(admin: true), 'exempt');
      expect(r(init: false), 'not_initialized');
      expect(r(consent: false), 'no_consent');
    });

    test('우선순위: 관리자 > 미초기화 > 동의 없음', () {
      expect(r(admin: true, init: false, consent: false), 'exempt');
      expect(r(init: false, consent: false), 'not_initialized');
    });

    test('광고 비활성·미지원 플랫폼은 기록하지 않는다', () {
      expect(r(supported: false), isNull);
      expect(r(supported: false, admin: true, init: false, consent: false),
          isNull);
    });

    test('모두 정상이면 null (정책 게이트로 진행)', () {
      expect(r(), isNull);
    });

    test('maybeShowInterstitial 조기 반환에서도 onClose는 정확히 1회', () async {
      // 테스트 환경: dotenv 미초기화 → 광고 비활성 경로.
      final ads = AdsService.instance;
      final before = ads.log.events.length;
      var closed = 0;
      await ads.maybeShowInterstitial(
          isPlatformAdmin: true,
          onClose: () => closed++,
          placement: 'game_save');
      await ads.maybeShowInterstitial(
          isPlatformAdmin: false, onClose: () => closed++);
      expect(closed, 2);
      expect(ads.log.events.length, before, reason: '비활성 환경은 기록 안 함');
    });
  });
}
