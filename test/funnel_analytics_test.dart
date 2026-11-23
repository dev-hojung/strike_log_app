import 'package:flutter_bowling/core/services/analytics/analytics_service.dart';
import 'package:flutter_bowling/core/services/analytics/funnel_tracker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBackend implements AnalyticsBackend {
  final events = <(String, Map<String, Object>)>[];
  final props = <String, String>{};
  final screens = <String>[];

  @override
  Future<void> logEvent(String name, Map<String, Object> params) async =>
      events.add((name, Map.of(params)));

  @override
  Future<void> setUserProperty(String name, String value) async =>
      props[name] = value;

  @override
  Future<void> logScreenView(String screenName) async =>
      screens.add(screenName);

  List<Map<String, Object>> paramsOf(String name) =>
      events.where((e) => e.$1 == name).map((e) => e.$2).toList();
}

void main() {
  group('AnalyticsService 개인정보 가드', () {
    late _FakeBackend backend;
    late AnalyticsService svc;

    setUp(() {
      backend = _FakeBackend();
      svc = AnalyticsService.forTest(backend);
    });

    test('허용 안 된 파라미터(이메일·닉네임·점수·ID)는 제거된다', () async {
      await svc.logEvent(AnalyticsEvents.gameComplete, {
        'mode': 'personal',
        'is_first': 'true',
        'email': 'a@b.com',
        'nickname': 'kim',
        'total_score': 214,
        'user_id': '12',
      });
      expect(backend.events.single.$2, {'mode': 'personal', 'is_first': 'true'});
    });

    test('자유 텍스트 값은 허용 키라도 버린다', () async {
      await svc.logEvent(AnalyticsEvents.login, {'method': 'a@b.com'});
      await svc.logEvent(AnalyticsEvents.clubJoin, {'via': 'My Club Name'});
      expect(backend.events.map((e) => e.$2), everyElement(isEmpty));
    });

    test('days_since_first는 0~7 정수만', () async {
      await svc.logEvent(AnalyticsEvents.repeatRecord7d, {'days_since_first': 300});
      await svc.logEvent(AnalyticsEvents.repeatRecord7d, {'days_since_first': 3});
      expect(backend.events[0].$2, isEmpty);
      expect(backend.events[1].$2, {'days_since_first': 3});
    });

    test('목록에 없는 이벤트·화면·사용자 속성은 보내지 않는다', () async {
      await svc.logEvent('score_entered', {'mode': 'personal'});
      await svc.logScreen('SomeRandomRoute');
      await svc.setUserProperty('nickname', 'kim');
      expect(backend.events, isEmpty);
      expect(backend.screens, isEmpty);
      expect(backend.props, isEmpty);
    });

    test('backend가 없으면 no-op', () async {
      final off = AnalyticsService.forTest(backend)..backend = null;
      await off.logEvent(AnalyticsEvents.login, {'method': 'email'});
      expect(backend.events, isEmpty);
    });

    test('입력 시간 구간', () {
      expect(inputDurationBucket(const Duration(minutes: 2)), '<3m');
      expect(inputDurationBucket(const Duration(minutes: 3)), '3-10m');
      expect(inputDurationBucket(const Duration(minutes: 29)), '10-30m');
      expect(inputDurationBucket(const Duration(hours: 1)), '30m+');
    });
  });

  group('FunnelTracker', () {
    late _FakeBackend backend;
    late DateTime now;
    late FunnelTracker tracker;

    FunnelTracker build() => FunnelTracker(
          clock: () => now,
          analytics: AnalyticsService.forTest(backend),
        );

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      backend = _FakeBackend();
      now = DateTime(2026, 11, 23, 12);
      tracker = build();
    });

    test('신규 계정(서버 0게임): 첫 게임만 is_first=true', () async {
      await tracker.onLogin('u1');
      await tracker.ensurePriorGamesChecked(() async => 0);

      await tracker.logGameStart(mode: 'personal');
      await tracker.logGameComplete(mode: 'personal');
      await tracker.logGameStart(mode: 'personal');

      final starts = backend.paramsOf(AnalyticsEvents.gameStart);
      final completes = backend.paramsOf(AnalyticsEvents.gameComplete);
      expect(starts.map((p) => p['is_first']), ['true', 'false']);
      expect(completes.single['is_first'], 'true');
    });

    test('재설치한 기존 계정(서버 게임 있음): is_first=false', () async {
      await tracker.onLogin('u1');
      await tracker.ensurePriorGamesChecked(() async => 5);
      await tracker.logGameStart(mode: 'club');
      await tracker.logGameComplete(mode: 'club');
      expect(backend.paramsOf(AnalyticsEvents.gameStart).single['is_first'],
          'false');
      expect(backend.paramsOf(AnalyticsEvents.gameComplete).single['is_first'],
          'false');
      expect(backend.paramsOf(AnalyticsEvents.repeatRecord7d), isEmpty);
    });

    test('서버 확인 실패면 is_first=false (중복보다 누락)', () async {
      await tracker.ensurePriorGamesChecked(() async => null);
      await tracker.logGameComplete(mode: 'personal');
      expect(backend.paramsOf(AnalyticsEvents.gameComplete).single['is_first'],
          'false');
    });

    test('7일 안 두 번째 완료에서 repeat 1번, 세 번째는 없음', () async {
      await tracker.ensurePriorGamesChecked(() async => 0);
      await tracker.logGameComplete(mode: 'personal');
      now = now.add(const Duration(days: 3, hours: 2));
      await tracker.logGameComplete(mode: 'personal');
      now = now.add(const Duration(days: 1));
      await tracker.logGameComplete(mode: 'personal');

      final repeats = backend.paramsOf(AnalyticsEvents.repeatRecord7d);
      expect(repeats, [
        {'days_since_first': 3}
      ]);
    });

    test('168시간 경계: 직전은 기록, 직후는 기록 안 함', () async {
      await tracker.ensurePriorGamesChecked(() async => 0);
      await tracker.logGameComplete(mode: 'personal');
      now = now.add(const Duration(hours: 168));
      await tracker.logGameComplete(mode: 'personal');
      expect(backend.paramsOf(AnalyticsEvents.repeatRecord7d).single,
          {'days_since_first': 7});

      // 새 사용자: 168시간 + 1분
      SharedPreferences.setMockInitialValues({});
      backend.events.clear();
      now = DateTime(2026, 11, 23, 12);
      tracker = build();
      await tracker.ensurePriorGamesChecked(() async => 0);
      await tracker.logGameComplete(mode: 'personal');
      now = now.add(const Duration(hours: 168, minutes: 1));
      await tracker.logGameComplete(mode: 'personal');
      expect(backend.paramsOf(AnalyticsEvents.repeatRecord7d), isEmpty);
    });

    test('8일째 완료는 기록 안 하고 이후에도 판정 종료', () async {
      await tracker.ensurePriorGamesChecked(() async => 0);
      await tracker.logGameComplete(mode: 'personal');
      now = now.add(const Duration(days: 8));
      await tracker.logGameComplete(mode: 'personal');
      now = now.subtract(const Duration(days: 5)); // 시계를 되돌려도
      await tracker.logGameComplete(mode: 'personal');
      expect(backend.paramsOf(AnalyticsEvents.repeatRecord7d), isEmpty);
    });

    test('다른 계정으로 로그인하면 퍼널 상태 초기화', () async {
      await tracker.onLogin('u1');
      await tracker.ensurePriorGamesChecked(() async => 0);
      await tracker.logGameComplete(mode: 'personal');

      await tracker.onLogin('u2');
      expect(tracker.serverZeroConfirmed, isFalse);
      await tracker.ensurePriorGamesChecked(() async => 0);
      await tracker.logGameComplete(mode: 'personal');
      expect(
          backend.paramsOf(AnalyticsEvents.gameComplete).map((p) => p['is_first']),
          ['true', 'true']);
    });

    test('같은 계정 재로그인은 상태 유지', () async {
      await tracker.onLogin('u1');
      await tracker.ensurePriorGamesChecked(() async => 0);
      await tracker.logGameComplete(mode: 'personal');
      await tracker.onLogin('u1');
      await tracker.logGameComplete(mode: 'personal');
      expect(
          backend.paramsOf(AnalyticsEvents.gameComplete).map((p) => p['is_first']),
          ['true', 'false']);
    });

    test('첫 게임을 끝낸 뒤엔 서버 확인 API를 다시 호출하지 않는다', () async {
      var calls = 0;
      Future<int?> fetch() async {
        calls++;
        return 0;
      }

      await tracker.ensurePriorGamesChecked(fetch);
      await tracker.logGameComplete(mode: 'personal');
      final fresh = build(); // 앱 재시작
      await fresh.ensurePriorGamesChecked(fetch);
      expect(calls, 1);
    });
  });

  group('클럽 생성·가입 확정 판정 (QA #42)', () {
    late _FakeBackend backend;
    late FunnelTracker tracker;

    Map<String, Object> club(String id, String leader) =>
        {'id': id, 'leader_id': leader, 'name': 'Secret Club 이름'};

    List<String> names() => backend.events.map((e) => e.$1).toList();

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      backend = _FakeBackend();
      tracker = FunnelTracker(analytics: AnalyticsService.forTest(backend));
    });

    test('첫 조회는 기준선만 저장 — 기존 클럽을 가입·생성으로 세지 않는다', () async {
      await tracker.reconcileClubs([club('7', 'u1'), club('8', 'u9')], 'u1');
      expect(backend.events, isEmpty);
      expect(backend.props['has_club'], 'yes');
    });

    test('신청 이벤트는 확정 이벤트와 다른 이름이다', () {
      expect(AnalyticsService.sanitize(AnalyticsEvents.clubCreateRequest, {}),
          isEmpty);
      expect(AnalyticsEvents.clubCreateRequest,
          isNot(AnalyticsEvents.clubCreate));
      expect(AnalyticsEvents.clubJoinRequest, isNot(AnalyticsEvents.clubJoin));
      // stage 파라미터는 더 이상 허용하지 않는다.
      expect(
          AnalyticsService.sanitize(
              AnalyticsEvents.clubCreate, {'stage': 'request'}),
          isEmpty);
    });

    test('가입 신청 후 승인돼 목록에 나타나면 club_join(via=search) 1번', () async {
      await tracker.reconcileClubs([], 'u1'); // 기준선
      await tracker.markJoinRequested('search');
      await tracker.reconcileClubs([], 'u1'); // 아직 승인 전
      expect(backend.events, isEmpty);
      expect(backend.props['has_club'], 'no');

      await tracker.reconcileClubs([club('5', 'u9')], 'u1'); // 승인됨
      await tracker.reconcileClubs([club('5', 'u9')], 'u1'); // 다시 조회
      expect(names(), ['club_join']);
      expect(backend.paramsOf('club_join').single, {'via': 'search'});
      expect(backend.props['has_club'], 'yes');
    });

    test('생성 신청 승인 → 내가 클럽장인 새 클럽 → club_create 1번 (파라미터 없음)',
        () async {
      await tracker.reconcileClubs([], 'u1');
      await tracker.reconcileClubs([club('3', 'u1')], 'u1');
      await tracker.reconcileClubs([club('3', 'u1')], 'u1');
      expect(names(), ['club_create']);
      expect(backend.paramsOf('club_create').single, isEmpty);
    });

    test('신청 경로를 모르면 via=other, 경로는 한 번 쓰고 지운다', () async {
      await tracker.reconcileClubs([], 'u1');
      await tracker.markJoinRequested('code');
      await tracker.reconcileClubs([club('1', 'u9')], 'u1');
      await tracker.reconcileClubs([], 'u1'); // 탈퇴
      await tracker.reconcileClubs([club('2', 'u8')], 'u1'); // 다른 경로로 가입
      expect(backend.paramsOf('club_join'), [
        {'via': 'code'},
        {'via': 'other'},
      ]);
    });

    test('동시에 여러 화면에서 호출해도 중복 기록하지 않는다', () async {
      await tracker.reconcileClubs([], 'u1');
      await Future.wait([
        tracker.reconcileClubs([club('5', 'u9')], 'u1'),
        tracker.reconcileClubs([club('5', 'u9')], 'u1'),
      ]);
      expect(names(), ['club_join']);
    });

    test('다른 계정으로 로그인하면 기준선을 새로 잡는다', () async {
      await tracker.onLogin('u1');
      await tracker.reconcileClubs([], 'u1');
      await tracker.onLogin('u2');
      await tracker.reconcileClubs([club('9', 'u7')], 'u2'); // u2의 기존 클럽
      expect(backend.events, isEmpty);
    });

    test('클럽 이름·ID는 이벤트로 나가지 않는다', () async {
      await tracker.reconcileClubs([], 'u1');
      await tracker.reconcileClubs([club('5', 'u9')], 'u1');
      final sent = backend.events.expand((e) => e.$2.values).join(' ');
      expect(sent.contains('5'), isFalse);
      expect(sent.contains('Secret'), isFalse);
    });
  });
}
