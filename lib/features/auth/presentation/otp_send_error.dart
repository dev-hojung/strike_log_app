import 'package:dio/dio.dart';

import '../../../core/errors/api_error_classifier.dart';

/// `POST /email/send-otp` 문구 (strike_log_api #247).
/// 앱에 아직 ARB 다국어가 없어 한국어로 두고, 영어 문구는 주석으로 함께 적는다.
class OtpSendStrings {
  OtpSendStrings._();

  /// EN: A verification code has been sent to your email.
  static const sent = '이메일로 인증번호가 발송되었습니다.';

  /// EN: This is taking longer than usual. Check your inbox, and if there's no email, try again in a minute.
  static const timeout = '응답이 늦어지고 있어요. 메일함을 확인하고, 메일이 없으면 1분 뒤 다시 요청해 주세요.';
}

/// OTP 발송 요청 실패 문구.
///
/// - 응답 시간 초과 → OTP 전용 지연 안내 (가입 API용 "로그인을 먼저 시도" 문구를 쓰지 않는다)
/// - 그 밖 → [ApiErrorClassifier] 메시지. 503 `OTP_DELIVERY_FAILED`·429 쿨다운 등은 서버 message를 그대로 쓴다.
/// 원시 예외 문자열("DioException …")은 내보내지 않는다.
String otpSendErrorMessage(Object error) {
  if (error is DioException &&
      (error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout)) {
    return OtpSendStrings.timeout;
  }
  return ApiErrorClassifier.from(error).message;
}

/// OTP 발송 성공 문구. 서버가 `delivery: 'delayed'`(Resend 응답 지연)로 답하면 서버 안내 문구를 쓴다.
String otpSentMessage(Object? responseData) {
  if (responseData is Map && responseData['delivery'] == 'delayed') {
    final msg = responseData['message'];
    if (msg is String && msg.isNotEmpty) return msg;
  }
  return OtpSendStrings.sent;
}
