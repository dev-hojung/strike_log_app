import 'package:dio/dio.dart';
import 'package:flutter_bowling/features/auth/presentation/otp_send_error.dart';
import 'package:flutter_test/flutter_test.dart';

/// strike_log_api #247 OTP 발송 실패·지연 문구 (spec T12).
void main() {
  final req = RequestOptions(path: '/email/send-otp');
  const failMsg = '인증 메일을 보내지 못했어요. 잠시 후 다시 시도해 주세요.';

  DioException bad(int status, Object? data) => DioException(
        requestOptions: req,
        type: DioExceptionType.badResponse,
        response: Response(requestOptions: req, statusCode: status, data: data),
      );

  group('otpSendErrorMessage', () {
    test('503 OTP_DELIVERY_FAILED → 서버 문구 그대로, 접두어 없음', () {
      final msg = otpSendErrorMessage(bad(503, {
        'statusCode': 503,
        'error': 'Service Unavailable',
        'code': 'OTP_DELIVERY_FAILED',
        'message': failMsg,
      }));
      expect(msg, failMsg);
      expect(msg.contains('발송 실패:'), isFalse);
    });

    test('receiveTimeout·sendTimeout → OTP 전용 지연 문구(로그인 안내 아님)', () {
      for (final t in [
        DioExceptionType.receiveTimeout,
        DioExceptionType.sendTimeout
      ]) {
        final msg =
            otpSendErrorMessage(DioException(requestOptions: req, type: t));
        expect(msg, OtpSendStrings.timeout);
        expect(msg.contains('로그인'), isFalse);
      }
    });

    test('429 쿨다운 → 서버 문구', () {
      const m = '인증번호는 42초 후에 다시 요청할 수 있습니다.';
      expect(
          otpSendErrorMessage(bad(429, {'statusCode': 429, 'message': m})), m);
    });

    test('message 없는 5xx → 분류기 기본 문구', () {
      expect(otpSendErrorMessage(bad(502, '<html>bad gateway</html>')),
          '서버 오류가 발생했습니다. 잠시 후 다시 시도해주세요.');
    });

    test('결과에 원시 예외 문자열이 없다', () {
      final inputs = <Object>[
        bad(503, {'message': failMsg}),
        bad(500, null),
        DioException(
            requestOptions: req, type: DioExceptionType.connectionError),
        DioException(
            requestOptions: req, type: DioExceptionType.receiveTimeout),
        Exception('서버 응답 오류'),
      ];
      for (final e in inputs) {
        expect(otpSendErrorMessage(e).contains('DioException'), isFalse);
        expect(otpSendErrorMessage(e).contains('Exception'), isFalse);
      }
    });
  });

  group('otpSentMessage', () {
    test('일반 성공 → 기존 고정 문구', () {
      expect(otpSentMessage({'success': true, 'message': '인증번호가 발송되었습니다.'}),
          OtpSendStrings.sent);
      expect(otpSentMessage(null), OtpSendStrings.sent);
    });

    test('delivery=delayed → 서버 지연 문구', () {
      const m = '메일 발송이 지연되고 있어요. 잠시 후 메일함을 확인해 주세요.';
      expect(
          otpSentMessage(
              {'success': true, 'delivery': 'delayed', 'message': m}),
          m);
    });

    test('delayed인데 message가 없으면 기존 문구', () {
      expect(otpSentMessage({'delivery': 'delayed'}), OtpSendStrings.sent);
    });
  });
}
