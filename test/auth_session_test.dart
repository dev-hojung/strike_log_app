import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_bowling/core/errors/api_error.dart';
import 'package:flutter_bowling/core/errors/api_error_classifier.dart';
import 'package:flutter_bowling/core/services/api_client.dart';
import 'package:flutter_bowling/core/services/auth_session.dart';
import 'package:flutter_bowling/core/services/auth_token_storage.dart';
import 'package:flutter_bowling/core/services/refresh_token_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ─── 테스트 도구 ──────────────────────────────────────────────────────
class MemoryStore implements SecureKeyValueStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

class ThrowingStore implements SecureKeyValueStore {
  @override
  Future<String?> read(String key) async => throw Exception('keystore broken');
  @override
  Future<void> write(String key, String value) async => throw Exception('x');
  @override
  Future<void> delete(String key) async => throw Exception('x');
}

typedef Handler = Future<ResponseBody> Function(RequestOptions o);

class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.handler);
  Handler handler;
  final calls = <RequestOptions>[];

  int count(String path) => calls.where((c) => c.path == path).length;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    calls.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody jsonBody(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

String _b64(Map<String, Object?> m) =>
    base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');

/// 서명 없는 테스트용 JWT (앱은 exp/ver만 디코드한다)
String makeJwt({int? ver, required DateTime exp, String sub = 'user-1'}) {
  final payload = <String, Object?>{
    'sub': sub,
    'email': 'u@test.com',
    'exp': exp.millisecondsSinceEpoch ~/ 1000,
    if (ver != null) 'ver': ver,
    if (ver != null) 'sid': 'sid-1',
  };
  return '${_b64({'alg': 'HS256', 'typ': 'JWT'})}.${_b64(payload)}.sig';
}

Dio newDio(FakeAdapter adapter) =>
    Dio(BaseOptions(baseUrl: 'http://test.local'))..httpClientAdapter = adapter;

void main() {
  late MemoryStore secure;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AuthTokenStorage.init();
    secure = MemoryStore();
    RefreshTokenStorage.debugSetStore(secure);
    ApiClient.resetUnauthorizedGuard();
  });

  group('AuthTokenStorage (F-A2)', () {
    test('ver 없는 토큰은 레거시, exp 디코드', () async {
      final exp = DateTime.utc(2027, 1, 1);
      await AuthTokenStorage.save(makeJwt(exp: exp));
      expect(AuthTokenStorage.isLegacy, isTrue);
      expect(AuthTokenStorage.expiresAt, exp);
      await AuthTokenStorage.save(makeJwt(ver: 2, exp: exp));
      expect(AuthTokenStorage.isLegacy, isFalse);
      await AuthTokenStorage.save('garbage');
      expect(AuthTokenStorage.isLegacy, isFalse);
      expect(AuthTokenStorage.expiresAt, isNull);
    });
  });

  group('RefreshTokenStorage (F-A1, AC-A14)', () {
    test('보안 저장소 읽기 실패 → null, 예외 전파 없음', () async {
      RefreshTokenStorage.debugSetStore(ThrowingStore());
      expect(await RefreshTokenStorage.read(), isNull);
      await RefreshTokenStorage.save('rt'); // 쓰기 실패해도 메모리엔 남음
      expect(await RefreshTokenStorage.read(), 'rt');
      await RefreshTokenStorage.clear();
      expect(await RefreshTokenStorage.read(), isNull);
    });

    test('읽기 실패 상태에서 refresh → rejected (재로그인 경로)', () async {
      RefreshTokenStorage.debugSetStore(ThrowingStore());
      final adapter = FakeAdapter((o) async => jsonBody(200, {}));
      final session = AuthSession.forTest(newDio(adapter));
      expect(await session.refresh(), RefreshResult.rejected);
      expect(adapter.calls, isEmpty);
    });
  });

  group('AuthSession.refresh (F-A3)', () {
    test('동시 3회 호출 → 서버 1회, 새 토큰 저장', () async {
      await RefreshTokenStorage.save('rt-old');
      final newAccess = makeJwt(ver: 2, exp: DateTime.now().add(const Duration(hours: 1)));
      final gate = Completer<void>();
      final adapter = FakeAdapter((o) async {
        await gate.future;
        return jsonBody(200, {
          'access_token': newAccess,
          'access_token_expires_in': 3600,
          'refresh_token': 'rt-new',
        });
      });
      final session = AuthSession.forTest(newDio(adapter));
      final futures = [session.refresh(), session.refresh(), session.refresh()];
      gate.complete();
      final results = await Future.wait(futures);
      expect(results, everyElement(RefreshResult.success));
      expect(adapter.count('/auth/refresh'), 1);
      expect(adapter.calls.single.data, {'refresh_token': 'rt-old'});
      expect(adapter.calls.single.headers['X-Auth-Version'], '2');
      expect(AuthTokenStorage.current, newAccess);
      expect(secure.data.values, contains('rt-new'));
    });

    test('401 → rejected, 404(옛 서버) → rejected, 500·네트워크 → transient', () async {
      await RefreshTokenStorage.save('rt');
      final adapter = FakeAdapter((o) async => jsonBody(401, {'code': 'refresh_invalid'}));
      final session = AuthSession.forTest(newDio(adapter));
      expect(await session.refresh(), RefreshResult.rejected);
      adapter.handler = (o) async => jsonBody(404, {});
      expect(await session.refresh(), RefreshResult.rejected);
      adapter.handler = (o) async => jsonBody(500, {});
      expect(await session.refresh(), RefreshResult.transientFailure);
      adapter.handler = (o) async =>
          throw DioException.connectionError(requestOptions: o, reason: 'offline');
      expect(await session.refresh(), RefreshResult.transientFailure);
      // transient 동안 토큰은 그대로
      expect(await RefreshTokenStorage.read(), 'rt');
    });

    test('갱신 중 로그아웃(clearAll)되면 받은 토큰을 저장하지 않는다', () async {
      await RefreshTokenStorage.save('rt');
      final gate = Completer<void>();
      final adapter = FakeAdapter((o) async {
        await gate.future;
        return jsonBody(200, {'access_token': 'a.b.c', 'refresh_token': 'rt-new'});
      });
      final session = AuthSession.forTest(newDio(adapter));
      final f = session.refresh();
      await Future<void>.delayed(Duration.zero);
      session.onSessionCleared();
      await RefreshTokenStorage.clear();
      gate.complete();
      expect(await f, RefreshResult.rejected);
      expect(await RefreshTokenStorage.read(), isNull);
      expect(AuthTokenStorage.current, isNull);
    });
  });

  group('레거시 전환 (F-A5, AC-A6/A7, AC-C2)', () {
    Future<AuthSession> withLegacy(FakeAdapter adapter) async {
      await AuthTokenStorage.save(
          makeJwt(exp: DateTime.now().add(const Duration(days: 3))));
      return AuthSession.forTest(newDio(adapter));
    }

    test('성공 → refresh 저장, Authorization에 레거시 토큰, 재로그인 없음', () async {
      final v2 = makeJwt(ver: 2, exp: DateTime.now().add(const Duration(hours: 1)));
      final adapter = FakeAdapter((o) async =>
          jsonBody(200, {'access_token': v2, 'refresh_token': 'rt-up'}));
      final session = await withLegacy(adapter);
      final legacy = AuthTokenStorage.current;
      expect(await session.upgradeLegacyIfNeeded(), UpgradeResult.success);
      expect(adapter.calls.single.path, '/auth/upgrade');
      expect(adapter.calls.single.headers['Authorization'], 'Bearer $legacy');
      expect(AuthTokenStorage.current, v2);
      expect(await RefreshTokenStorage.read(), 'rt-up');
      // 이후엔 전환 불필요
      expect(await session.upgradeLegacyIfNeeded(), UpgradeResult.notNeeded);
    });

    test('401 expired, 409 conflict, 404(옛 서버)·오프라인 transient', () async {
      final adapter = FakeAdapter((o) async => jsonBody(401, {}));
      final session = await withLegacy(adapter);
      expect(await session.upgradeLegacyIfNeeded(), UpgradeResult.expired);
      adapter.handler = (o) async => jsonBody(409, {});
      expect(await session.upgradeLegacyIfNeeded(), UpgradeResult.conflict);
      adapter.handler = (o) async => jsonBody(404, {});
      expect(await session.upgradeLegacyIfNeeded(), UpgradeResult.transient);
      adapter.handler = (o) async =>
          throw DioException.connectionError(requestOptions: o, reason: 'offline');
      expect(await session.upgradeLegacyIfNeeded(), UpgradeResult.transient);
    });

    test('v2 토큰이면 전환하지 않는다', () async {
      await AuthTokenStorage.save(
          makeJwt(ver: 2, exp: DateTime.now().add(const Duration(hours: 1))));
      final adapter = FakeAdapter((o) async => jsonBody(200, {}));
      final session = AuthSession.forTest(newDio(adapter));
      expect(await session.upgradeLegacyIfNeeded(), UpgradeResult.notNeeded);
      expect(adapter.calls, isEmpty);
    });

    test('만료된 레거시 + 시작 훅 → 강제 로그아웃 1회 (AC-A7)', () async {
      var logouts = 0;
      ApiClient.onUnauthorized = () => logouts++;
      final adapter = FakeAdapter((o) async => jsonBody(401, {}));
      final session = await withLegacy(adapter);
      await session.onAppForeground();
      await session.onAppForeground();
      expect(logouts, 1);
      ApiClient.onUnauthorized = null;
    });
  });

  group('ensureFreshAccessToken (F-A5)', () {
    test('만료 5분 이상 남으면 호출 안 함, 임박하면 refresh', () async {
      await RefreshTokenStorage.save('rt');
      final adapter = FakeAdapter((o) async => jsonBody(200, {
            'access_token':
                makeJwt(ver: 2, exp: DateTime.now().add(const Duration(hours: 1))),
            'refresh_token': 'rt2',
          }));
      final session = AuthSession.forTest(newDio(adapter));
      await AuthTokenStorage.save(
          makeJwt(ver: 2, exp: DateTime.now().add(const Duration(minutes: 30))));
      expect(await session.ensureFreshAccessToken(), isNull);
      expect(adapter.calls, isEmpty);
      await AuthTokenStorage.save(
          makeJwt(ver: 2, exp: DateTime.now().add(const Duration(minutes: 2))));
      expect(await session.ensureFreshAccessToken(), RefreshResult.success);
      expect(adapter.count('/auth/refresh'), 1);
    });
  });

  group('logoutRemote (F-A8, AC-A10)', () {
    test('/auth/logout 호출, 실패·타임아웃이어도 예외 없음', () async {
      await RefreshTokenStorage.save('rt');
      final adapter = FakeAdapter((o) async => jsonBody(200, {'ok': true}));
      final session = AuthSession.forTest(newDio(adapter));
      await session.logoutRemote();
      expect(adapter.calls.single.path, '/auth/logout');
      expect(adapter.calls.single.data, {'refresh_token': 'rt'});
      adapter.handler = (o) => Completer<ResponseBody>().future; // 응답 없음
      await session.logoutRemote(timeout: const Duration(milliseconds: 50));
    });
  });

  // ─── 인터셉터 (F-A4) ───────────────────────────────────────────────
  group('AuthInterceptor', () {
    late FakeAdapter authAdapter;
    late AuthSession session;
    late FakeAdapter apiAdapter;
    late Dio api;
    late List<String> rejections;
    late String oldAccess;
    late String newAccess;

    setUp(() async {
      oldAccess = makeJwt(ver: 2, exp: DateTime.now().subtract(const Duration(minutes: 1)));
      newAccess = makeJwt(ver: 2, exp: DateTime.now().add(const Duration(hours: 1)), sub: 'user-1x');
      await AuthTokenStorage.save(oldAccess);
      await RefreshTokenStorage.save('rt');
      authAdapter = FakeAdapter((o) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return jsonBody(200, {'access_token': newAccess, 'refresh_token': 'rt2'});
      });
      session = AuthSession.forTest(newDio(authAdapter));
      rejections = [];
      apiAdapter = FakeAdapter((o) async {
        final auth = o.headers['Authorization'];
        if (auth == 'Bearer $newAccess') return jsonBody(200, {'path': o.path});
        return jsonBody(401, {'statusCode': 401, 'code': 'token_expired'});
      });
      api = newDio(apiAdapter);
      api.interceptors.add(AuthInterceptor(
        dio: api,
        refresher: session,
        tokenProvider: () => AuthTokenStorage.current,
        onSessionRejected: rejections.add,
      ));
    });

    test('AC-A2: 동시 401 3건 → refresh 1회, 각 요청 1회 재시도 후 성공', () async {
      final res = await Future.wait([
        api.get('/a'),
        api.get('/b'),
        api.get('/c'),
      ]);
      expect(res.map((r) => r.data['path']), ['/a', '/b', '/c']);
      expect(authAdapter.count('/auth/refresh'), 1);
      for (final p in ['/a', '/b', '/c']) {
        expect(apiAdapter.count(p), 2, reason: p);
      }
      expect(rejections, isEmpty);
      expect(apiAdapter.calls.first.headers['X-Auth-Version'], '2');
    });

    test('AC-A3: refresh 거부 → onSessionRejected(refresh_rejected), 401 전달', () async {
      authAdapter.handler = (o) async => jsonBody(401, {'code': 'refresh_invalid'});
      await expectLater(
        api.get('/a'),
        throwsA(isA<DioException>()
            .having((e) => e.response?.statusCode, 'status', 401)),
      );
      expect(rejections, ['refresh_rejected']);
    });

    test('AC-A3: 동시 3건 거부여도 강제 로그아웃 콜백은 1회', () async {
      authAdapter.handler = (o) async => jsonBody(401, {});
      var logouts = 0;
      ApiClient.onUnauthorized = () => logouts++;
      final guarded = newDio(apiAdapter);
      guarded.interceptors.add(AuthInterceptor(
        dio: guarded,
        refresher: session,
        tokenProvider: () => AuthTokenStorage.current,
        onSessionRejected: ApiClient.handleSessionRejected,
      ));
      await Future.wait([
        guarded.get('/a').catchError((_) => Response(requestOptions: RequestOptions())),
        guarded.get('/b').catchError((_) => Response(requestOptions: RequestOptions())),
        guarded.get('/c').catchError((_) => Response(requestOptions: RequestOptions())),
      ]);
      expect(logouts, 1);
      expect(authAdapter.count('/auth/refresh'), 1);
      ApiClient.onUnauthorized = null;
    });

    test('AC-A4: 오프라인 → 로그아웃 없음, network 오류로 분류, 복귀 후 정상', () async {
      authAdapter.handler = (o) async =>
          throw DioException.connectionError(requestOptions: o, reason: 'offline');
      DioException? caught;
      try {
        await api.get('/a');
      } on DioException catch (e) {
        caught = e;
      }
      expect(caught?.type, DioExceptionType.connectionError);
      expect(ApiErrorClassifier.fromDio(caught!).type, ApiErrorType.network);
      expect(rejections, isEmpty);
      expect(await RefreshTokenStorage.read(), 'rt');
      // 네트워크 복귀
      authAdapter.handler = (o) async =>
          jsonBody(200, {'access_token': newAccess, 'refresh_token': 'rt2'});
      final r = await api.get('/a');
      expect(r.statusCode, 200);
    });

    test('재시도한 요청이 또 401 → retry_401 로그아웃 (무한 루프 없음)', () async {
      apiAdapter.handler = (o) async => jsonBody(401, {'code': 'token_invalid'});
      await expectLater(api.get('/a'), throwsA(isA<DioException>()));
      expect(apiAdapter.count('/a'), 2);
      expect(authAdapter.count('/auth/refresh'), 1);
      expect(rejections, ['retry_401']);
    });

    test('AC-A12: 로그인 401 → refresh 없음, 로그아웃 없음', () async {
      apiAdapter.handler = (o) async => jsonBody(401, {'message': 'wrong'});
      await expectLater(
          api.post('/users/login', data: {}), throwsA(isA<DioException>()));
      expect(authAdapter.calls, isEmpty);
      expect(rejections, isEmpty);
    });

    test('세션과 무관한 401 code → 그대로 전달', () async {
      apiAdapter.handler = (o) async => jsonBody(401, {'code': 'something_else'});
      await expectLater(api.get('/a'), throwsA(isA<DioException>()));
      expect(authAdapter.calls, isEmpty);
      expect(rejections, isEmpty);
    });

    test('AC-A11: 비밀번호 불일치 400 → refresh·로그아웃 없음', () async {
      apiAdapter.handler = (o) async =>
          jsonBody(400, {'code': 'invalid_current_password', 'message': '현재 비밀번호가 일치하지 않습니다.'});
      await expectLater(
          api.post('/users/u1/change-password', data: {}), throwsA(isA<DioException>()));
      expect(authAdapter.calls, isEmpty);
      expect(rejections, isEmpty);
    });

    test('다른 요청이 이미 갱신했으면 refresh 없이 새 토큰으로 재시도', () async {
      // 요청은 old로 나갔지만 응답 전에 토큰이 바뀐 상황
      apiAdapter.handler = (o) async {
        if (o.headers['Authorization'] == 'Bearer $oldAccess') {
          await AuthTokenStorage.save(newAccess);
          return jsonBody(401, {'code': 'token_expired'});
        }
        return jsonBody(200, {'path': o.path});
      };
      final r = await api.get('/a');
      expect(r.statusCode, 200);
      expect(authAdapter.calls, isEmpty);
    });

    test('가입 요청에는 v2 헤더를 붙이지 않는다', () async {
      apiAdapter.handler = (o) async => jsonBody(201, {});
      await api.post('/users/signup', data: {});
      expect(apiAdapter.calls.single.headers.containsKey('X-Auth-Version'), isFalse);
    });
  });

  test('isExcludedPath', () {
    expect(AuthInterceptor.isExcludedPath('/users/login'), isTrue);
    expect(AuthInterceptor.isExcludedPath('/users/forgot-password/reset'), isTrue);
    expect(AuthInterceptor.isExcludedPath('/auth/refresh'), isTrue);
    expect(AuthInterceptor.isExcludedPath('/users/abc'), isFalse);
    expect(AuthInterceptor.isExcludedPath('http://x.y/auth/logout'), isTrue);
  });
}
