// #168 클럽 생성 신청 "대기" 항목 표시 — 화면 + HTTP 연동 시험.
//
// 서버를 띄울 수 없는 환경이라(운영 DB 보호) 앱의 실제 Dio 싱글턴(ApiClient)에
// 가짜 HTTP 어댑터를 꽂아, 서버 계약(경로·상태코드·응답 형식·권한)을 흉내 내는
// 인메모리 백엔드로 신청자/관리자 화면의 전체 흐름을 검증한다.
// 화면 크기는 360x690dp(작은 폰)로 고정해 오버플로도 함께 잡는다.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bowling/core/services/api_client.dart';
import 'package:flutter_bowling/features/group/presentation/pages/admin_creation_requests_page.dart';
import 'package:flutter_bowling/features/group/presentation/pages/my_groups_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const applicantId = 'user-applicant';
const otherId = 'user-other';
const adminId = 'user-admin';

/// 서버 계약을 흉내 내는 인메모리 백엔드.
/// - /groups/creation-requests/me : requester_id == 토큰 사용자만 (groups.service.ts listMyRequests)
/// - /groups/creation-requests    : 관리자 아니면 403 (common/admin.ts assertPlatformAdmin)
/// - requester 에는 password 를 넣지 않는다 (user.entity.ts select:false)
class FakeBackend implements HttpClientAdapter {
  FakeBackend({required this.currentUser});

  String currentUser;
  final adminIds = {adminId};
  final requests = <Map<String, dynamic>>[];
  final memberships = <String, int>{}; // userId -> groupId
  final groups = <int, Map<String, dynamic>>{};
  int _nextId = 1;

  /// 경로별 강제 실패 (상태코드, null이면 네트워크 오류)
  final failures = <String, int?>{};

  /// 강제 실패 시 돌려줄 본문 (#172). 없으면 `{statusCode, message:'forced <code>'}`.
  final failureBodies = <String, Object>{};
  final calls = <String>[];

  Map<String, dynamic> addRequest(String requester, String name,
      {String status = 'pending'}) {
    final r = {
      'id': _nextId++,
      'requester_id': requester,
      'name': name,
      'description': '$name 설명',
      'status': status,
      'reject_reason': null,
      'created_at': '2026-12-01T10:00:00.000Z',
      'requester': {
        'id': requester,
        'nickname': '닉-$requester',
        'email': '$requester@test.com',
      },
    };
    requests.add(r);
    return r;
  }

  void joinGroup(String userId, String name) {
    final id = 100 + groups.length;
    groups[id] = {
      'id': id,
      'name': name,
      'subscription_status': 'active',
    };
    memberships[userId] = id;
  }

  ResponseBody _json(int status, Object body) => ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    final path = o.path;
    final key = '${o.method} $path';
    calls.add(o.uri.toString());
    if (failures.containsKey(key)) {
      final code = failures[key];
      if (code == null) {
        throw DioException.connectionError(
            requestOptions: o, reason: 'offline (test)');
      }
      return _json(
          code,
          failureBodies[key] ??
              {'statusCode': code, 'message': 'forced $code'});
    }

    if (o.method == 'GET' && path == '/groups/me') {
      final gid = memberships[currentUser];
      return _json(200, gid == null ? [] : [groups[gid]]);
    }
    if (o.method == 'GET' && path == '/groups/me/pending-join-requests-count') {
      return _json(200, {'count': 0});
    }
    final members = RegExp(r'^/groups/(\d+)/members-with-stats$').firstMatch(path);
    if (o.method == 'GET' && members != null) {
      return _json(200, [
        {
          'user_id': currentUser,
          'role': 'MEMBER',
          'avg_score': 150,
          'user': {'id': currentUser, 'nickname': '나'},
        }
      ]);
    }
    if (o.method == 'GET' && path == '/groups/creation-requests/me') {
      return _json(
          200, requests.where((r) => r['requester_id'] == currentUser).toList());
    }
    if (o.method == 'GET' && path == '/groups/creation-requests') {
      if (!adminIds.contains(currentUser)) {
        return _json(403, {'statusCode': 403, 'message': '관리자 권한이 필요합니다.'});
      }
      final status = o.queryParameters['status'];
      return _json(
          200,
          requests
              .where((r) => status == null || r['status'] == status)
              .toList());
    }
    final action =
        RegExp(r'^/groups/creation-requests/(\d+)/(approve|reject|cancel)$')
            .firstMatch(path);
    if (o.method == 'POST' && action != null) {
      final id = int.parse(action.group(1)!);
      final r = requests.firstWhere((e) => e['id'] == id);
      switch (action.group(2)) {
        case 'approve':
          if (!adminIds.contains(currentUser)) return _json(403, {});
          r['status'] = 'approved';
          joinGroup(r['requester_id'] as String, r['name'] as String);
        case 'reject':
          if (!adminIds.contains(currentUser)) return _json(403, {});
          r['status'] = 'rejected';
          final body = o.data is String ? jsonDecode(o.data) : o.data;
          r['reject_reason'] = (body as Map)['reason'];
        case 'cancel':
          if (r['requester_id'] != currentUser) return _json(403, {});
          r['status'] = 'cancelled';
      }
      return _json(201, r);
    }
    return _json(404, {'statusCode': 404, 'message': 'not mocked: $key'});
  }

  @override
  void close({bool force = false}) {}
}

late FakeBackend backend;

Future<void> useUser(String userId) async {
  backend.currentUser = userId;
  SharedPreferences.setMockInitialValues({'user_id': userId});
}

Future<void> pumpPage(WidgetTester tester, Widget page) async {
  await tester.binding.setSurfaceSize(const Size(360, 690));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData.dark(),
    home: page,
  ));
  await tester.pumpAndSettle();
}

/// 비어 있는 ListView 영역에서도 찾을 수 있도록 스크롤해서 확인한다.
Finder text(String s) => find.text(s, skipOffstage: false);

void main() {
  late HttpClientAdapter original;

  setUpAll(() {
    original = ApiClient().dio.httpClientAdapter;
    // LogInterceptor 출력이 테스트 로그를 덮지 않게 제거
    ApiClient().dio.interceptors.removeWhere((i) => i is LogInterceptor);
  });
  tearDownAll(() => ApiClient().dio.httpClientAdapter = original);

  setUp(() {
    backend = FakeBackend(currentUser: applicantId);
    ApiClient().dio.httpClientAdapter = backend;
  });

  group('신청자 클럽 탭 (MyGroupsPage)', () {
    testWidgets('AC1·AC2: 클럽 없음 + 대기 신청 → 승인 대기 화면과 카드', (tester) async {
      await useUser(applicantId);
      backend.addRequest(applicantId, '강남볼링클럽');
      await pumpPage(tester, const MyGroupsPage());

      expect(find.text('클럽 생성 승인 대기 중'), findsOneWidget);
      expect(find.text('강남볼링클럽'), findsOneWidget);
      expect(find.text('신청 취소'), findsOneWidget);

      // AC2: 앱 재진입(페이지 새로 생성)에도 서버 기준으로 그대로
      await tester.pumpWidget(const SizedBox());
      await pumpPage(tester, const MyGroupsPage());
      expect(find.text('클럽 생성 승인 대기 중'), findsOneWidget);
    });

    testWidgets('AC3: 다른 클럽 소속이어도 상단에 "심사 중" 카드, 취소하면 사라짐',
        (tester) async {
      await useUser(applicantId);
      backend.addRequest(applicantId, '새클럽');
      backend.joinGroup(applicantId, '기존클럽');
      await pumpPage(tester, const MyGroupsPage());

      expect(find.text('클럽 생성 신청 심사 중'), findsOneWidget);
      expect(find.text('새클럽'), findsOneWidget);

      await tester.tap(find.text('신청 취소'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('취소하기'));
      await tester.pumpAndSettle();

      expect(backend.requests.single['status'], 'cancelled');
      expect(find.text('클럽 생성 신청 심사 중'), findsNothing);
      expect(find.text('새클럽'), findsNothing);
    });

    testWidgets('AC4: 신청 조회 500 → 실패 배너, 복구 후 다시 시도 → 대기 화면',
        (tester) async {
      await useUser(applicantId);
      backend.addRequest(applicantId, '강남볼링클럽');
      backend.failures['GET /groups/creation-requests/me'] = 500;
      await pumpPage(tester, const MyGroupsPage());

      expect(find.text('클럽 생성 신청 내역을 불러오지 못했어요'), findsOneWidget);
      expect(find.text('클럽 생성 승인 대기 중'), findsNothing);

      backend.failures.clear();
      await tester.tap(find.text('다시 시도'));
      await tester.pumpAndSettle();
      expect(find.text('클럽 생성 신청 내역을 불러오지 못했어요'), findsNothing);
      expect(find.text('클럽 생성 승인 대기 중'), findsOneWidget);
    });

    testWidgets('AC4: 클럽 있음 + 신청 조회 네트워크 오류 → 클럽 화면 + 실패 배너',
        (tester) async {
      await useUser(applicantId);
      backend.joinGroup(applicantId, '기존클럽');
      backend.failures['GET /groups/creation-requests/me'] = null;
      await pumpPage(tester, const MyGroupsPage());

      expect(find.text('기존클럽'), findsWidgets);
      expect(find.text('클럽 생성 신청 내역을 불러오지 못했어요'), findsOneWidget);
    });

    testWidgets('AC5: 취소 후 대기 화면이 사라지고 빈 화면(클럽 만들기)으로', (tester) async {
      await useUser(applicantId);
      backend.addRequest(applicantId, '강남볼링클럽');
      await pumpPage(tester, const MyGroupsPage());

      await tester.tap(find.text('신청 취소'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('취소하기'));
      await tester.pumpAndSettle();

      expect(find.text('클럽 생성 승인 대기 중'), findsNothing);
      expect(find.text('강남볼링클럽'), findsNothing);
      // 빈 화면 회귀: 대기 화면도 오류 화면도 아님
      expect(find.text('클럽 생성 신청 내역을 불러오지 못했어요'), findsNothing);
    });

    testWidgets('C7: 클럽이 없어진 뒤 새로고침하면 이전 클럽 대신 대기 화면', (tester) async {
      await useUser(applicantId);
      backend.joinGroup(applicantId, '탈퇴할클럽');
      await pumpPage(tester, const MyGroupsPage());
      expect(find.text('탈퇴할클럽'), findsWidgets);

      backend.memberships.remove(applicantId);
      backend.addRequest(applicantId, '새로신청');
      await tester.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
      await tester.pumpAndSettle();

      expect(find.text('탈퇴할클럽'), findsNothing);
      expect(find.text('클럽 생성 승인 대기 중'), findsOneWidget);
    });
  });

  group('관리자 화면 (AdminCreationRequestsPage)', () {
    testWidgets('AC6: 대기 탭에 신청자 닉네임·이메일, 탭 숫자', (tester) async {
      backend.addRequest(applicantId, '강남볼링클럽');
      backend.addRequest(otherId, '반려된클럽', status: 'rejected');
      await useUser(adminId);
      await pumpPage(tester, const AdminCreationRequestsPage());

      expect(find.text('대기 (1)'), findsOneWidget);
      expect(find.text('승인 (0)'), findsOneWidget);
      expect(find.text('반려 (1)'), findsOneWidget);
      expect(find.text('강남볼링클럽'), findsOneWidget);
      expect(find.textContaining('닉-$applicantId'), findsWidgets);
      expect(find.textContaining('$applicantId@test.com'), findsWidgets);
      // 서버에 status 쿼리를 정확히 보냈는지
      expect(backend.calls.where((c) => c.contains('status=pending')), isNotEmpty);
    });

    testWidgets('AC7: 승인 → 대기에서 사라지고 승인 탭으로, 신청자 클럽 탭에 새 클럽',
        (tester) async {
      backend.addRequest(applicantId, '강남볼링클럽');
      await useUser(adminId);
      await pumpPage(tester, const AdminCreationRequestsPage());

      await tester.tap(find.text('승인').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('진행'));
      await tester.pumpAndSettle();

      expect(find.text('대기 (0)'), findsOneWidget);
      expect(find.text('승인 (1)'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await useUser(applicantId);
      await pumpPage(tester, const MyGroupsPage());
      expect(find.text('강남볼링클럽'), findsWidgets);
      expect(find.text('클럽 생성 신청 심사 중'), findsNothing);
    });

    testWidgets('AC8: 반려 → 반려 탭으로, 신청자 클럽 탭은 빈 화면', (tester) async {
      backend.addRequest(applicantId, '강남볼링클럽');
      await useUser(adminId);
      await pumpPage(tester, const AdminCreationRequestsPage());

      await tester.tap(find.text('반려').last);
      await tester.pumpAndSettle();
      // 반려 사유 시트: 첫 번째 사유 선택 후 확인
      await tester.tap(find.byType(RadioListTile<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('반려하기'));
      await tester.pumpAndSettle();

      expect(find.text('대기 (0)'), findsOneWidget);
      expect(find.text('반려 (1)'), findsOneWidget);
      expect(backend.requests.single['status'], 'rejected');
      expect(backend.requests.single['reject_reason'], isNotNull);

      await tester.pumpWidget(const SizedBox());
      await useUser(applicantId);
      await pumpPage(tester, const MyGroupsPage());
      expect(find.text('클럽 생성 승인 대기 중'), findsNothing);
      expect(find.text('강남볼링클럽'), findsNothing);
    });

    testWidgets('AC9: 대기 탭만 500 → 오류 화면 + "–", 다른 탭은 정상', (tester) async {
      backend.addRequest(applicantId, '승인된클럽', status: 'approved');
      await useUser(adminId);
      // 상태별로 실패를 주기 위해 경로 대신 쿼리를 보고 실패시킨다
      final real = backend;
      ApiClient().dio.httpClientAdapter = _FailPendingTab(real, 500);
      await pumpPage(tester, const AdminCreationRequestsPage());

      expect(find.text('대기 (–)'), findsOneWidget);
      expect(find.text('승인 (1)'), findsOneWidget);
      expect(find.text('목록을 불러오지 못했어요'), findsOneWidget);
      expect(find.text('(오류 코드: 500)'), findsOneWidget);
      expect(find.text('내역이 없습니다.'), findsNothing);

      // 복구 후 다시 시도 → 정상 0건이면 그때만 "내역이 없습니다."
      ApiClient().dio.httpClientAdapter = real;
      await tester.tap(find.text('다시 시도'));
      await tester.pumpAndSettle();
      expect(find.text('대기 (0)'), findsOneWidget);
      expect(find.text('내역이 없습니다.'), findsOneWidget);
    });

    testWidgets('AC9: 네트워크 오류 → 세 탭 모두 "–"와 네트워크 오류 표시', (tester) async {
      await useUser(adminId);
      backend.failures['GET /groups/creation-requests'] = null;
      await pumpPage(tester, const AdminCreationRequestsPage());

      expect(find.text('대기 (–)'), findsOneWidget);
      expect(find.text('승인 (–)'), findsOneWidget);
      expect(find.text('반려 (–)'), findsOneWidget);
      expect(find.text('(네트워크 오류)'), findsOneWidget);
    });

    testWidgets('AC10: 일반 계정이 관리자 화면에 들어오면 403이 "0건"이 아닌 오류로 보임',
        (tester) async {
      backend.addRequest(otherId, '남의신청');
      await useUser(applicantId);
      await pumpPage(tester, const AdminCreationRequestsPage());

      expect(find.text('대기 (–)'), findsOneWidget);
      expect(find.text('(오류 코드: 403)'), findsOneWidget);
      expect(find.text('남의신청'), findsNothing);
    });
  });

  group('관리자 승인 실패 사유 표시 (#172)', () {
    const f2 = '신청자가 이미 다른 클럽에 가입되어 있어 승인할 수 없습니다. 신청을 반려해주세요.';
    const approveKey = 'POST /groups/creation-requests/1/approve';

    Future<void> openAndApprove(WidgetTester tester) async {
      await tester.tap(find.text('승인').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('진행'));
      await tester.pumpAndSettle();
    }

    Future<void> setUpPending(WidgetTester tester) async {
      backend.addRequest(applicantId, '강남볼링클럽');
      await useUser(adminId);
      await pumpPage(tester, const AdminCreationRequestsPage());
    }

    void force409() {
      backend.failures[approveKey] = 409;
      backend.failureBodies[approveKey] = {
        'statusCode': 409,
        'message': f2,
        'error': 'Conflict',
      };
    }

    testWidgets('AC8: 409 → F2 원문 + "반려하기", 카드는 대기 탭에 남음', (tester) async {
      await setUpPending(tester);
      force409();
      await openAndApprove(tester);

      expect(find.text(f2), findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, '반려하기'), findsOneWidget);
      expect(find.text('승인 실패'), findsNothing);
      expect(find.text('대기 (1)'), findsOneWidget);
      expect(find.text('강남볼링클럽'), findsOneWidget);
      expect(backend.requests.single['status'], 'pending');
    });

    testWidgets('AC9: "반려하기" → 사유 시트 → 반려 탭으로, reject_reason 저장',
        (tester) async {
      await setUpPending(tester);
      force409();
      await openAndApprove(tester);

      await tester.tap(find.widgetWithText(SnackBarAction, '반려하기'));
      await tester.pumpAndSettle();
      expect(find.text('반려 사유 선택'), findsOneWidget);
      await tester.tap(find.byType(RadioListTile<String>).at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, '반려하기'));
      await tester.pumpAndSettle();

      expect(backend.requests.single['status'], 'rejected');
      expect(backend.requests.single['reject_reason'], 'duplicate');
      expect(find.text('대기 (0)'), findsOneWidget);
      expect(find.text('반려 (1)'), findsOneWidget);
    });

    testWidgets('AC10: "반려하기" → 시트를 그냥 닫으면 reject 0건, pending 유지',
        (tester) async {
      await setUpPending(tester);
      force409();
      await openAndApprove(tester);

      await tester.tap(find.widgetWithText(SnackBarAction, '반려하기'));
      await tester.pumpAndSettle();
      expect(find.text('반려 사유 선택'), findsOneWidget);
      // 시트 바깥(모달 배리어)을 눌러 닫는다
      await tester.tapAt(const Offset(180, 20));
      await tester.pumpAndSettle();

      expect(find.text('반려 사유 선택'), findsNothing);
      expect(backend.calls.where((c) => c.endsWith('/reject')), isEmpty);
      expect(backend.requests.single['status'], 'pending');
      expect(find.text('대기 (1)'), findsOneWidget);
    });

    testWidgets('AC11: 500 + 서버 문구 → 문구만, 버튼 없음', (tester) async {
      await setUpPending(tester);
      backend.failures[approveKey] = 500;
      backend.failureBodies[approveKey] = {
        'statusCode': 500,
        'message': '서버 오류'
      };
      await openAndApprove(tester);

      expect(find.text('서버 오류'), findsOneWidget);
      expect(find.byType(SnackBarAction), findsNothing);
      expect(find.text('대기 (1)'), findsOneWidget);
    });

    testWidgets('AC12: 네트워크 오류 → "승인 실패", 버튼 없음', (tester) async {
      await setUpPending(tester);
      backend.failures[approveKey] = null;
      await openAndApprove(tester);

      expect(find.text('승인 실패'), findsOneWidget);
      expect(find.byType(SnackBarAction), findsNothing);
    });

    testWidgets('AC19: 300자 넘는 문구도 360dp에서 오버플로 없이 최대 4줄', (tester) async {
      await setUpPending(tester);
      final long = '아주 긴 서버 문구입니다. ' * 30; // 400자 이상
      backend.failures[approveKey] = 409;
      backend.failureBodies[approveKey] = {'statusCode': 409, 'message': long};
      await openAndApprove(tester);

      expect(tester.takeException(), isNull);
      final t = tester.widget<Text>(find.text(long.trim()));
      expect(t.maxLines, 4);
      expect(t.overflow, TextOverflow.ellipsis);
      expect(find.widgetWithText(SnackBarAction, '반려하기'), findsOneWidget);
    });

    testWidgets('AC20: 409가 연달아 두 번 나도 SnackBar는 하나', (tester) async {
      await setUpPending(tester);
      force409();
      await openAndApprove(tester);
      await openAndApprove(tester);

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text(f2), findsOneWidget);
      expect(backend.calls.where((c) => c.endsWith('/approve')), hasLength(2));
    });
  });

  group('권한 계약 (AC11)', () {
    testWidgets('신청자 화면에 다른 사용자의 대기 신청은 보이지 않음', (tester) async {
      backend.addRequest(otherId, '남의신청');
      await useUser(applicantId);
      await pumpPage(tester, const MyGroupsPage());

      expect(find.text('남의신청'), findsNothing);
      expect(find.text('클럽 생성 승인 대기 중'), findsNothing);
    });
  });
}

/// status=pending 요청만 지정한 상태코드로 실패시키는 래퍼.
class _FailPendingTab implements HttpClientAdapter {
  _FailPendingTab(this.inner, this.code);
  final FakeBackend inner;
  final int code;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) {
    if (o.path == '/groups/creation-requests' &&
        o.queryParameters['status'] == 'pending') {
      return Future.value(ResponseBody.fromString(
        jsonEncode({'statusCode': code}),
        code,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      ));
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}
