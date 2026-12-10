// #206 클럽 생성 승인제 → 즉시 생성: 생성 화면 문구·결과 처리 시험.
//
// 서버를 띄우지 않고(운영 DB 보호) 가짜 HTTP 어댑터를 꽂은 서비스를 화면에 주입한다.
// 화면 크기는 360x690dp(작은 폰)로 고정해 오버플로도 함께 잡는다.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bowling/features/group/data/services/group_creation_requests_service.dart';
import 'package:flutter_bowling/features/group/presentation/pages/create_club_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

/// 생성 화면을 "이전 화면" 위에 push한 상태로 띄운다 (확인 → pop 검증용).
Future<_FakeAdapter> _pumpPage(
  WidgetTester tester,
  ResponseBody Function(RequestOptions) handler,
) async {
  tester.view.physicalSize = const Size(360, 690);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final adapter = _FakeAdapter(handler);
  final dio = Dio(BaseOptions(baseUrl: 'http://test.local'))
    ..httpClientAdapter = adapter;
  final service = GroupCreationRequestsService(dio: dio);

  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => CreateClubPage(requestsService: service),
              ),
            ),
            child: const Text('내 클럽 화면'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('내 클럽 화면'));
  await tester.pumpAndSettle();
  return adapter;
}

Future<void> _submit(WidgetTester tester, String name) async {
  await tester.enterText(find.byType(TextField).first, name);
  await tester.ensureVisible(find.text('클럽 만들기'));
  await tester.tap(find.text('클럽 만들기'));
  // 성공 다이얼로그가 떠 있는 동안 버튼 로딩 스피너가 계속 돌아 pumpAndSettle이 끝나지 않는다.
  // 고정 프레임으로 진행한다.
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'user_id': 'user-1'});
  });

  testWidgets('버튼 문구는 "클럽 만들기" (승인 신청 문구 없음)', (tester) async {
    await _pumpPage(tester, (_) => _json(201, {}));
    expect(find.text('클럽 만들기'), findsOneWidget);
    expect(find.text('생성 신청하기'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('201 → "클럽이 생성되었어요" 다이얼로그, 확인 시 이전 화면으로 돌아감', (tester) async {
    final adapter = await _pumpPage(
      tester,
      (_) => _json(201, {
        'id': 42,
        'name': '스트라이크 클럽',
        'status': 'approved',
        'approved_group_id': 99,
      }),
    );
    await _submit(tester, '스트라이크 클럽');

    expect(adapter.requests.single.path, '/groups/creation-requests');
    expect(adapter.requests.single.method, 'POST');
    expect(find.text('클럽이 생성되었어요'), findsOneWidget);
    expect(find.text('초대 코드를 공유해 멤버를 모아보세요.'), findsOneWidget);
    expect(find.textContaining('관리자 승인'), findsNothing);
    expect(find.text('신청이 접수되었습니다'), findsNothing);

    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(find.byType(CreateClubPage), findsNothing);
    expect(find.text('내 클럽 화면'), findsOneWidget);
  });

  testWidgets('409 → 서버 문구를 그대로 스낵바로, 화면 유지', (tester) async {
    const msg = '클럽은 하루 최대 2번까지 만들 수 있어요. 내일 다시 시도해주세요.';
    await _pumpPage(tester, (_) => _json(409, {'statusCode': 409, 'message': msg}));
    await _submit(tester, '스트라이크 클럽');

    expect(find.text(msg), findsOneWidget);
    expect(find.text('클럽이 생성되었어요'), findsNothing);
    expect(find.byType(CreateClubPage), findsOneWidget);
  });

  testWidgets('그 외 HTTP 실패 → "클럽 생성 실패: {서버 문구}"', (tester) async {
    await _pumpPage(
      tester,
      (_) => _json(500, {'statusCode': 500, 'message': '서버 오류'}),
    );
    await _submit(tester, '스트라이크 클럽');

    expect(find.text('클럽 생성 실패: 서버 오류'), findsOneWidget);
    expect(find.textContaining('신청 실패'), findsNothing);
  });

  testWidgets('예상 밖 오류 → 고정 문구, 예외 원문은 화면에 노출하지 않음', (tester) async {
    // 로그인 정보가 없으면 StateError('로그인이 필요합니다.')가 난다.
    SharedPreferences.setMockInitialValues({});
    final adapter = await _pumpPage(tester, (_) => _json(201, {}));
    await _submit(tester, '스트라이크 클럽');

    expect(adapter.requests, isEmpty);
    expect(find.text('클럽을 만들지 못했어요. 잠시 후 다시 시도해주세요.'), findsOneWidget);
    expect(find.textContaining('StateError'), findsNothing);
    expect(find.textContaining('Bad state'), findsNothing);
  });

  testWidgets('이름이 비어 있으면 요청하지 않는다 (회귀)', (tester) async {
    final adapter = await _pumpPage(tester, (_) => _json(201, {}));
    await tester.ensureVisible(find.text('클럽 만들기'));
    await tester.tap(find.text('클럽 만들기'));
    await tester.pumpAndSettle();

    expect(adapter.requests, isEmpty);
    expect(find.text('클럽 이름을 입력해주세요.'), findsOneWidget);
  });
}
