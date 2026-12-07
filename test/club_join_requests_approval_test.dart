// #172 운영진 가입 신청 승인 실패 사유 표시 — 화면 + HTTP 연동 시험.
//
// #168 flow test와 같은 방식으로 앱의 Dio 싱글턴(ApiClient)에 가짜 HTTP 어댑터를 꽂아
// 서버 계약(#169: 이미 다른 클럽 소속이면 승인 409)을 흉내 낸다. 화면 크기는 360x690dp.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bowling/core/services/api_client.dart';
import 'package:flutter_bowling/core/services/pending_join_requests_service.dart';
import 'package:flutter_bowling/features/group/presentation/pages/club_join_requests_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const clubId = 5;
const f3 = '신청자가 이미 다른 클럽에 가입되어 있어 승인할 수 없습니다.';

class FakeJoinBackend implements HttpClientAdapter {
  final requests = <Map<String, dynamic>>[
    {'id': 'req-1', 'userId': 'u1', 'nickname': '닉1', 'message': '가입하고 싶어요'},
    {'id': 'req-2', 'userId': 'u2', 'nickname': '닉2', 'message': ''},
  ];

  /// 경로별 강제 실패: (상태코드, 본문). 상태코드 null이면 네트워크 오류.
  final failures = <String, (int?, Object?)>{};
  final calls = <String>[];

  ResponseBody _json(int status, Object? body) => ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    final key = '${o.method} ${o.path}';
    calls.add(key);
    if (failures.containsKey(key)) {
      final (code, body) = failures[key]!;
      if (code == null) {
        throw DioException.connectionError(
            requestOptions: o, reason: 'offline (test)');
      }
      return _json(code, body);
    }
    if (o.method == 'GET' && o.path == '/groups/$clubId/join-requests') {
      return _json(200, requests);
    }
    if (o.method == 'GET' &&
        o.path == '/groups/me/pending-join-requests-count') {
      return _json(200, {'count': requests.length});
    }
    final m = RegExp(r'^/groups/(\d+)/join-requests/([^/]+)/(approve|reject)$')
        .firstMatch(o.path);
    if (o.method == 'POST' && m != null) {
      requests.removeWhere((r) => r['id'] == m.group(2));
      return _json(201, {'ok': true});
    }
    return _json(404, {'statusCode': 404, 'message': 'not mocked: $key'});
  }

  @override
  void close({bool force = false}) {}
}

late FakeJoinBackend backend;

String approveKey(String id) =>
    'POST /groups/$clubId/join-requests/$id/approve';
String rejectKey(String id) => 'POST /groups/$clubId/join-requests/$id/reject';

Future<void> pumpPage(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(360, 690));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData.dark(),
    home: const ClubJoinRequestsPage(clubId: clubId, clubName: '테스트클럽'),
  ));
  await tester.pumpAndSettle();
}

/// 첫 번째 카드(req-1)의 버튼
Finder approveButton() => find.widgetWithText(ElevatedButton, '승인').first;
Finder rejectButton() => find.widgetWithText(OutlinedButton, '거절').first;

void force409(String id) {
  backend.failures[approveKey(id)] =
      (409, {'statusCode': 409, 'message': f3, 'error': 'Conflict'});
}

void main() {
  late HttpClientAdapter original;

  setUpAll(() {
    original = ApiClient().dio.httpClientAdapter;
    ApiClient().dio.interceptors.removeWhere((i) => i is LogInterceptor);
  });
  tearDownAll(() => ApiClient().dio.httpClientAdapter = original);

  setUp(() {
    SharedPreferences.setMockInitialValues({'user_id': 'leader'});
    backend = FakeJoinBackend();
    ApiClient().dio.httpClientAdapter = backend;
    PendingJoinRequestsService.instance.reset();
  });

  testWidgets('AC13: (회귀) 승인 성공 → 카드 사라짐 + "가입을 승인했습니다."', (tester) async {
    PendingJoinRequestsService.instance.increment();
    PendingJoinRequestsService.instance.increment();
    await pumpPage(tester);
    expect(find.text('닉1'), findsOneWidget);

    await tester.tap(approveButton());
    await tester.pumpAndSettle();

    expect(find.text('닉1'), findsNothing);
    expect(find.text('닉2'), findsOneWidget);
    expect(find.text('가입을 승인했습니다.'), findsOneWidget);
    expect(PendingJoinRequestsService.instance.value, 1);
  });

  testWidgets('AC14: 409 → F3 원문 + "거절하기", 카드 남음, 처리 중 표시 풀림', (tester) async {
    PendingJoinRequestsService.instance.increment();
    await pumpPage(tester);
    force409('req-1');

    await tester.tap(approveButton());
    await tester.pumpAndSettle();

    expect(find.text(f3), findsOneWidget);
    expect(find.widgetWithText(SnackBarAction, '거절하기'), findsOneWidget);
    expect(find.text('닉1'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final btn = tester.widget<ElevatedButton>(approveButton());
    expect(btn.onPressed, isNotNull);
    // 실패면 뱃지 수를 줄이지 않는다
    expect(PendingJoinRequestsService.instance.value, 1);
  });

  testWidgets('AC15: "거절하기" → reject 1건, 카드 삭제, "가입 신청을 거절했습니다."',
      (tester) async {
    await pumpPage(tester);
    force409('req-1');
    await tester.tap(approveButton());
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(SnackBarAction, '거절하기'));
    await tester.pumpAndSettle();

    expect(backend.calls.where((c) => c == rejectKey('req-1')), hasLength(1));
    expect(find.text('닉1'), findsNothing);
    expect(find.text('가입 신청을 거절했습니다.'), findsOneWidget);
  });

  testWidgets('AC15: 카드에서 이미 거절한 뒤 "거절하기"를 눌러도 중복 요청 없음', (tester) async {
    await pumpPage(tester);
    force409('req-1');
    await tester.tap(approveButton());
    await tester.pump(); // SnackBar 표시 시작
    await tester.pump(const Duration(milliseconds: 500));

    // SnackBar가 떠 있는 동안 카드의 [거절]로 먼저 처리
    await tester.tap(rejectButton());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('닉1'), findsNothing);

    // 거절 성공 SnackBar는 409 SnackBar 뒤에 대기하므로 409 SnackBar의 버튼이 아직 보인다.
    final action = find.widgetWithText(SnackBarAction, '거절하기');
    expect(action, findsOneWidget);
    await tester.tap(action);
    await tester.pumpAndSettle();

    expect(backend.calls.where((c) => c == rejectKey('req-1')), hasLength(1));
  });

  testWidgets('AC16: 404 + 서버 문구 → 문구만, 버튼 없음', (tester) async {
    await pumpPage(tester);
    backend.failures[approveKey('req-1')] =
        (404, {'statusCode': 404, 'message': '가입 신청을 찾을 수 없습니다.'});
    await tester.tap(approveButton());
    await tester.pumpAndSettle();

    expect(find.text('가입 신청을 찾을 수 없습니다.'), findsOneWidget);
    expect(find.byType(SnackBarAction), findsNothing);
    expect(find.text('닉1'), findsOneWidget);
  });

  testWidgets('AC17: 네트워크 오류 → 기본 문구, 버튼 없음', (tester) async {
    await pumpPage(tester);
    backend.failures[approveKey('req-1')] = (null, null);
    await tester.tap(approveButton());
    await tester.pumpAndSettle();

    expect(find.text('처리에 실패했습니다. 다시 시도해주세요.'), findsOneWidget);
    expect(find.byType(SnackBarAction), findsNothing);
  });

  testWidgets('AC17: 본문에 message 없음(500) → 기본 문구', (tester) async {
    await pumpPage(tester);
    backend.failures[approveKey('req-1')] = (500, {'statusCode': 500});
    await tester.tap(approveButton());
    await tester.pumpAndSettle();

    expect(find.text('처리에 실패했습니다. 다시 시도해주세요.'), findsOneWidget);
    expect(find.byType(SnackBarAction), findsNothing);
  });

  testWidgets('AC18: (회귀) 카드 [거절] 성공·실패 문구 그대로', (tester) async {
    await pumpPage(tester);
    backend.failures[rejectKey('req-1')] =
        (409, {'statusCode': 409, 'message': '서버 문구는 거절에 쓰지 않음'});
    await tester.tap(rejectButton());
    await tester.pumpAndSettle();
    expect(find.text('처리에 실패했습니다. 다시 시도해주세요.'), findsOneWidget);
    expect(find.text('서버 문구는 거절에 쓰지 않음'), findsNothing);
    expect(find.byType(SnackBarAction), findsNothing);
    expect(find.text('닉1'), findsOneWidget);

    backend.failures.clear();
    ScaffoldMessenger.of(tester.element(find.text('닉1'))).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.tap(rejectButton());
    await tester.pumpAndSettle();
    expect(find.text('가입 신청을 거절했습니다.'), findsOneWidget);
    expect(find.text('닉1'), findsNothing);
  });

  testWidgets('AC19: 300자 넘는 문구도 오버플로 없이 최대 4줄', (tester) async {
    await pumpPage(tester);
    final long = '아주 긴 서버 문구입니다. ' * 30;
    backend.failures[approveKey('req-1')] =
        (409, {'statusCode': 409, 'message': long});
    await tester.tap(approveButton());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final t = tester.widget<Text>(find.text(long.trim()));
    expect(t.maxLines, 4);
    expect(t.overflow, TextOverflow.ellipsis);
  });

  testWidgets('AC20: 409가 연달아 두 번 나도 SnackBar는 하나', (tester) async {
    await pumpPage(tester);
    force409('req-1');
    await tester.tap(approveButton());
    await tester.pumpAndSettle();
    await tester.tap(approveButton());
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsOneWidget);
    expect(backend.calls.where((c) => c == approveKey('req-1')), hasLength(2));
  });

  testWidgets('F5: 버튼 있는 SnackBar는 6초 동안 보임', (tester) async {
    await pumpPage(tester);
    force409('req-1');
    await tester.tap(approveButton());
    await tester.pumpAndSettle();

    final bar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(bar.duration, const Duration(seconds: 6));
  });
}
