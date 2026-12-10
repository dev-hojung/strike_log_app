import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bowling/features/group/data/services/group_creation_requests_service.dart';

/// 경로별로 미리 정한 (상태코드, 본문)을 돌려주는 가짜 어댑터.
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

GroupCreationRequestsService _serviceWith(
    ResponseBody Function(RequestOptions) handler,
    {List<RequestOptions>? log}) {
  final adapter = _FakeAdapter(handler);
  final dio = Dio(BaseOptions(baseUrl: 'http://test.local'))
    ..httpClientAdapter = adapter;
  if (log != null) {
    // 테스트에서 요청 내역 확인용
    dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      log.add(o);
      h.next(o);
    }));
  }
  return GroupCreationRequestsService(dio: dio);
}

void main() {
  group('listMyRequests (#168)', () {
    test('200 + 목록 → 그대로 반환', () async {
      final service = _serviceWith((_) => _json(200, [
            {'id': 1, 'name': 'A클럽', 'status': 'pending'},
            {'id': 2, 'name': 'B클럽', 'status': 'rejected'},
          ]));
      final list = await service.listMyRequests();
      expect(list, hasLength(2));
      expect(list.first['status'], 'pending');
    });

    test('200 + 빈 배열 → 빈 목록 (정상 0건)', () async {
      final service = _serviceWith((_) => _json(200, []));
      expect(await service.listMyRequests(), isEmpty);
    });

    test('500 → 빈 목록이 아니라 CreationRequestsLoadException', () async {
      final service = _serviceWith((_) => _json(500, {
            'statusCode': 500,
            'message': "Unknown column 'admin_reminded_at'",
          }));
      await expectLater(
        service.listMyRequests(),
        throwsA(isA<CreationRequestsLoadException>()
            .having((e) => e.statusCode, 'statusCode', 500)
            .having((e) => e.message, 'message', contains('admin_reminded_at'))
            .having((e) => e.isUnauthorized, 'isUnauthorized', false)),
      );
    });

    test('응답이 배열이 아니면 실패로 알림', () async {
      final service = _serviceWith((_) => _json(200, {'oops': true}));
      await expectLater(service.listMyRequests(),
          throwsA(isA<CreationRequestsLoadException>()));
    });
  });

  group('listForAdmin (#168)', () {
    test('status 쿼리를 붙여 호출하고 목록 반환', () async {
      final log = <RequestOptions>[];
      final service = _serviceWith(
        (o) => _json(200, [
          {'id': 7, 'name': 'C클럽', 'status': o.queryParameters['status']},
        ]),
        log: log,
      );
      final list = await service.listForAdmin(status: 'pending');
      expect(list.single['status'], 'pending');
      expect(log.single.path, '/groups/creation-requests');
      expect(log.single.queryParameters, {'status': 'pending'});
    });

    test('403(관리자 아님) → 예외, statusCode 403', () async {
      final service = _serviceWith(
          (_) => _json(403, {'statusCode': 403, 'message': '관리자 권한이 없습니다.'}));
      await expectLater(
        service.listForAdmin(status: 'pending'),
        throwsA(isA<CreationRequestsLoadException>()
            .having((e) => e.statusCode, 'statusCode', 403)
            .having((e) => e.message, 'message', '관리자 권한이 없습니다.')),
      );
    });

    test('401 → isUnauthorized (오류 리포트 제외 대상)', () async {
      final service =
          _serviceWith((_) => _json(401, {'statusCode': 401, 'message': 'x'}));
      await expectLater(
        service.listForAdmin(status: 'approved'),
        throwsA(isA<CreationRequestsLoadException>()
            .having((e) => e.isUnauthorized, 'isUnauthorized', true)),
      );
    });

    test('네트워크 오류(응답 없음) → statusCode null 예외', () async {
      final service = _serviceWith((o) => throw DioException.connectionError(
          requestOptions: o, reason: 'offline'));
      await expectLater(
        service.listForAdmin(status: 'rejected'),
        throwsA(isA<CreationRequestsLoadException>()
            .having((e) => e.statusCode, 'statusCode', isNull)),
      );
    });
  });

  group('approve (#172)', () {
    const f2 = '신청자가 이미 다른 클럽에 가입되어 있어 승인할 수 없습니다. 신청을 반려해주세요.';

    test('AC1: 2xx → ok:true, 경로 확인', () async {
      final log = <RequestOptions>[];
      final service = _serviceWith((_) => _json(201, {'id': 3}), log: log);
      final r = await service.approve(requestId: 3);
      expect(r.ok, isTrue);
      expect(r.isMembershipConflict, isFalse);
      expect(log.single.path, '/groups/creation-requests/3/approve');
      expect(log.single.method, 'POST');
    });

    test('AC2: 409 + F2 → ok:false, 409, isMembershipConflict, 원문 그대로',
        () async {
      final service = _serviceWith((_) =>
          _json(409, {'statusCode': 409, 'message': f2, 'error': 'Conflict'}));
      final r = await service.approve(requestId: 1);
      expect(r.ok, isFalse);
      expect(r.statusCode, 409);
      expect(r.isMembershipConflict, isTrue);
      expect(r.message, f2);
    });

    test('AC3: message 배열 → 공백 항목 빼고 줄바꿈으로 이음', () async {
      final service = _serviceWith((_) => _json(400, {
            'statusCode': 400,
            'message': ['a', ' ', 'b', 3],
          }));
      final r = await service.approve(requestId: 1);
      expect(r.statusCode, 400);
      expect(r.isMembershipConflict, isFalse);
      expect(r.message, 'a\nb');
    });

    test('AC4: 빈 문자열·message 없음·Map 아님 → message null', () async {
      for (final body in <Object>[
        {'statusCode': 500, 'message': '   '},
        {'statusCode': 500},
        {'statusCode': 500, 'message': 42},
        {'statusCode': 500, 'message': []},
        'Internal Server Error',
      ]) {
        final service = _serviceWith((_) => _json(500, body));
        final r = await service.approve(requestId: 1);
        expect(r.ok, isFalse, reason: '$body');
        expect(r.statusCode, 500, reason: '$body');
        expect(r.message, isNull, reason: '$body');
      }
    });

    test('AC4: 네트워크 오류 → statusCode·message 모두 null', () async {
      final service = _serviceWith((o) => throw DioException.connectionError(
          requestOptions: o, reason: 'offline'));
      final r = await service.approve(requestId: 1);
      expect(r.ok, isFalse);
      expect(r.statusCode, isNull);
      expect(r.message, isNull);
    });
  });

  group('createRequest (AC6 회귀)', () {
    test('409 → CreationRequestConflictException(서버 문구)', () async {
      final service = _serviceWith((_) =>
          _json(409, {'statusCode': 409, 'message': '이미 심사 중인 신청이 있습니다!'}));
      await expectLater(
        service.createRequest(name: 'X'),
        throwsA(isA<CreationRequestConflictException>()
            .having((e) => e.message, 'message', '이미 심사 중인 신청이 있습니다!')),
      );
    });

    test('409 + message 없음 → 기본 문구 (#206: 즉시 생성 기준)', () async {
      final service = _serviceWith((_) => _json(409, {'statusCode': 409}));
      await expectLater(
        service.createRequest(name: 'X'),
        throwsA(isA<CreationRequestConflictException>()
            .having((e) => e.message, 'message', '지금은 클럽을 만들 수 없어요.')),
      );
    });

    test('400 + message 배열 → CreationRequestFailedException(줄바꿈 문구)', () async {
      final service = _serviceWith((_) => _json(400, {
            'statusCode': 400,
            'message': ['name must be shorter', 'name should not be empty'],
          }));
      await expectLater(
        service.createRequest(name: 'X'),
        throwsA(isA<CreationRequestFailedException>().having((e) => e.message,
            'message', 'name must be shorter\nname should not be empty')),
      );
    });
  });
}
