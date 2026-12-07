import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bowling/core/services/api_client.dart';
import 'package:flutter_bowling/features/auth/presentation/pages/signup_page.dart';
import 'package:flutter_bowling/features/auth/presentation/signup_error.dart';
import 'package:flutter_test/flutter_test.dart';

/// #170 회원가입 409 처리 테스트.
/// ApiClient 싱글톤의 HTTP 어댑터를 가짜로 바꿔 서버 응답을 흉내 낸다.
class _FakeAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  int signupStatus = 201;
  Map<String, dynamic> signupBody = {'access_token': 't', 'user': {}};
  Completer<void>? signupGate;

  int count(String path) => requests.where((r) => r.path == path).length;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    var status = 200;
    Object body = {'success': true};
    if (options.path == '/email/send-otp') {
      status = 201;
    } else if (options.path == '/users/signup') {
      if (signupGate != null) await signupGate!.future;
      status = signupStatus;
      body = signupBody;
    }
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _openVerifiedSignup(WidgetTester tester, _FakeAdapter adapter) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  late BuildContext rootCtx;
  await tester.pumpWidget(MaterialApp(
    home: Builder(builder: (ctx) {
      rootCtx = ctx;
      return const Scaffold(body: Text('LOGIN'));
    }),
  ));
  Navigator.of(rootCtx).push(MaterialPageRoute(builder: (_) => const SignupPage()));
  await tester.pumpAndSettle();

  await tester.enterText(find.widgetWithText(TextField, 'example@email.com'), '  User@Example.com ');
  await tester.tap(find.text('인증번호 전송'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.enterText(find.widgetWithText(TextField, '인증번호 6자리'), '123456');
  await tester.tap(find.text('확인'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));

  await tester.enterText(find.widgetWithText(TextField, '8자 이상 입력해주세요'), 'password123');
  await tester.enterText(find.widgetWithText(TextField, '비밀번호를 한 번 더 입력해주세요'), 'password123');
  await tester.enterText(find.widgetWithText(TextField, '닉네임을 입력해주세요'), 'bowler');
  await tester.tap(find.byType(Checkbox));
  await tester.pump();
}

/// 화면을 내려 SignupPage의 주기 타이머를 정리한다.
Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  late _FakeAdapter adapter;
  late HttpClientAdapter original;

  setUp(() {
    adapter = _FakeAdapter();
    original = ApiClient().dio.httpClientAdapter;
    ApiClient().dio.httpClientAdapter = adapter;
  });
  tearDown(() => ApiClient().dio.httpClientAdapter = original);

  testWidgets('409면 원시 예외 대신 안내 다이얼로그를 띄우고, 로그인하기로 돌아간다', (tester) async {
    adapter.signupStatus = 409;
    adapter.signupBody = {
      'statusCode': 409,
      'code': kEmailAlreadyRegisteredCode,
      'message': '이미 가입된 이메일입니다.',
    };
    await _openVerifiedSignup(tester, adapter);

    await tester.tap(find.text('가입하기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text(SignupStrings.emailTakenTitle), findsOneWidget);
    expect(find.text(SignupStrings.emailTakenBody), findsOneWidget);
    expect(find.text(SignupStrings.goReset), findsOneWidget);
    expect(find.textContaining('DioException'), findsNothing);

    // 이메일은 정규화(trim + 소문자)되어 전송된다.
    final sent = adapter.requests.firstWhere((r) => r.path == '/users/signup');
    expect((sent.data as Map)['email'], 'user@example.com');

    await tester.tap(find.text(SignupStrings.goLogin));
    await tester.pumpAndSettle();
    expect(find.text('LOGIN'), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('가입하기를 빠르게 두 번 눌러도 요청은 1번만 간다', (tester) async {
    adapter.signupGate = Completer<void>();
    await _openVerifiedSignup(tester, adapter);

    final button = find.text('가입하기');
    await tester.tap(button);
    await tester.tap(button, warnIfMissed: false); // 같은 프레임 안 두 번째 탭
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(adapter.count('/users/signup'), 1);

    adapter.signupGate!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(adapter.count('/users/signup'), 1);
    expect(find.text('LOGIN'), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('#171 가입 요청 본문에 인증 code가 들어간다', (tester) async {
    await _openVerifiedSignup(tester, adapter);
    await tester.tap(find.text('가입하기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    final sent = adapter.requests.firstWhere((r) => r.path == '/users/signup');
    expect((sent.data as Map)['code'], '123456');
    expect(find.text('LOGIN'), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('#171 400 EMAIL_NOT_VERIFIED면 인증 단계로 되돌리고 안내한다 (원시 예외 없음)',
      (tester) async {
    adapter.signupStatus = 400;
    adapter.signupBody = {
      'statusCode': 400,
      'code': kEmailNotVerifiedCode,
      'message': '이메일 인증이 만료되었거나 완료되지 않았습니다. 인증을 다시 진행해 주세요.',
    };
    await _openVerifiedSignup(tester, adapter);
    // 앞 단계 스낵바(발송·인증 완료)가 줄 서 있으므로 비운다. 실제 사용에서는 입력하는 동안 사라진다.
    tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).clearSnackBars();
    await tester.pump();

    await tester.tap(find.text('가입하기'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text(SignupStrings.verificationExpired), findsOneWidget);
    expect(find.textContaining('DioException'), findsNothing);
    // 이메일 칸이 다시 열리고 인증번호 전송 버튼이 보인다
    expect(find.text('인증번호 전송'), findsOneWidget);
    final emailField = tester.widget<TextField>(find.byType(TextField).first);
    expect(emailField.controller?.text.trim(), 'User@Example.com');
    expect(emailField.enabled, isTrue);
    // 입력해 둔 닉네임은 유지
    expect(find.text('bowler'), findsOneWidget);
    await _dispose(tester);
  });

  group('signup_error', () {
    DioException bad(int status, [Object? data]) => DioException(
          requestOptions: RequestOptions(path: '/users/signup'),
          type: DioExceptionType.badResponse,
          response: Response(
            requestOptions: RequestOptions(path: '/users/signup'),
            statusCode: status,
            data: data,
          ),
        );

    test('409는 code 유무와 관계없이 emailTaken', () {
      expect(classifySignupFailure(bad(409, {'code': kEmailAlreadyRegisteredCode})),
          SignupFailure.emailTaken);
      expect(classifySignupFailure(bad(409, {'message': 'x'})), SignupFailure.emailTaken);
    });

    test('400 EMAIL_NOT_VERIFIED는 notVerified, code 없는 400은 other (#171)', () {
      expect(classifySignupFailure(bad(400, {'code': kEmailNotVerifiedCode})),
          SignupFailure.notVerified);
      expect(signupErrorMessage(bad(400, {'code': kEmailNotVerifiedCode})),
          SignupStrings.verificationExpired);
      expect(classifySignupFailure(bad(400, {'message': 'x'})), SignupFailure.other);
    });

    test('응답 시간 초과는 timeout 안내', () {
      final e = DioException(
        requestOptions: RequestOptions(path: '/users/signup'),
        type: DioExceptionType.receiveTimeout,
      );
      expect(signupErrorMessage(e), SignupStrings.timeout);
    });

    test('그 밖의 오류는 서버 메시지 또는 일반 문구 — 원시 예외 문자열 없음', () {
      expect(signupErrorMessage(bad(400, {'message': '비밀번호는 8자 이상이어야 합니다.'})),
          '비밀번호는 8자 이상이어야 합니다.');
      final msg = signupErrorMessage(bad(500));
      expect(msg.contains('DioException'), isFalse);
      expect(signupErrorMessage(Exception('boom')).contains('boom'), isFalse);
    });

    test('이메일 정규화', () {
      expect(normalizeSignupEmail('  A@B.Com '), 'a@b.com');
    });
  });
}
