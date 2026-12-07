import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_bowling/features/group/data/services/club_join_requests_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// #172 AC5: ClubJoinRequestsService.approve()도 서버 상태 코드·문구를 돌려준다.
class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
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

(ClubJoinRequestsService, _FakeAdapter) _serviceWith(
    ResponseBody Function(RequestOptions) handler) {
  final adapter = _FakeAdapter(handler);
  final dio = Dio(BaseOptions(baseUrl: 'http://test.local'))
    ..httpClientAdapter = adapter;
  return (ClubJoinRequestsService(dio: dio), adapter);
}

void main() {
  const f3 = '신청자가 이미 다른 클럽에 가입되어 있어 승인할 수 없습니다.';

  group('approve (#172)', () {
    test('AC1: 2xx → ok:true, 경로 확인', () async {
      final (service, adapter) = _serviceWith((_) => _json(201, {}));
      final r = await service.approve(7, 'req-1');
      expect(r.ok, isTrue);
      expect(adapter.requests.single.path,
          '/groups/7/join-requests/req-1/approve');
    });

    test('AC2: 409 + F3 → isMembershipConflict, 원문 그대로', () async {
      final (service, _) = _serviceWith((_) =>
          _json(409, {'statusCode': 409, 'message': f3, 'error': 'Conflict'}));
      final r = await service.approve(7, 'req-1');
      expect(r.ok, isFalse);
      expect(r.statusCode, 409);
      expect(r.isMembershipConflict, isTrue);
      expect(r.message, f3);
    });

    test('AC3: message 배열 → 줄바꿈으로 이음', () async {
      final (service, _) = _serviceWith((_) => _json(400, {
            'statusCode': 400,
            'message': [' a ', '', 'b']
          }));
      final r = await service.approve(7, 'req-1');
      expect(r.message, 'a\nb');
      expect(r.isMembershipConflict, isFalse);
    });

    test('AC4: 빈 문구·message 없음·Map 아님 → message null', () async {
      for (final body in <Object>[
        {'message': ''},
        {'statusCode': 404},
        '<html>bad gateway</html>',
      ]) {
        final (service, _) = _serviceWith((_) => _json(502, body));
        final r = await service.approve(7, 'req-1');
        expect(r.ok, isFalse, reason: '$body');
        expect(r.statusCode, 502, reason: '$body');
        expect(r.message, isNull, reason: '$body');
      }
    });

    test('AC4: 네트워크 오류 → statusCode·message null', () async {
      final (service, _) = _serviceWith((o) =>
          throw DioException.connectionError(
              requestOptions: o, reason: 'offline'));
      final r = await service.approve(7, 'req-1');
      expect(r.ok, isFalse);
      expect(r.statusCode, isNull);
      expect(r.message, isNull);
    });
  });

  group('reject·fetchPending (AC6 회귀: bool·빈 목록 반환 유지)', () {
    test('reject 2xx → true, 409 → false', () async {
      final (ok, _) = _serviceWith((_) => _json(201, {}));
      expect(await ok.reject(7, 'req-1'), isTrue);
      final (ng, _) = _serviceWith((_) => _json(409, {'message': 'x'}));
      expect(await ng.reject(7, 'req-1'), isFalse);
    });

    test('fetchPending 목록 / 실패 시 빈 목록', () async {
      final (ok, _) = _serviceWith((_) => _json(200, [
            {'id': 'r1', 'nickname': 'n'}
          ]));
      expect(await ok.fetchPending(7), hasLength(1));
      final (ng, _) = _serviceWith((_) => _json(500, {}));
      expect(await ng.fetchPending(7), isEmpty);
    });
  });
}
