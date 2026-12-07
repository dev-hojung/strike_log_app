import 'package:dio/dio.dart';

import '../../../core/errors/api_error.dart';
import '../../../core/errors/api_error_classifier.dart';

/// 서버 `POST /users/signup` 409 응답의 `code` (strike_log_api #170).
const kEmailAlreadyRegisteredCode = 'EMAIL_ALREADY_REGISTERED';

/// 서버 `POST /users/signup` 400 응답의 `code` (strike_log_api #171).
/// 이메일 OTP 인증이 없거나·만료됐거나·이미 쓰였을 때. 인증 단계로 되돌린다.
const kEmailNotVerifiedCode = 'EMAIL_NOT_VERIFIED';

/// 회원가입 화면 문구 (#170). 앱에 아직 ARB 다국어가 없어 한국어로 두고,
/// 영어 문구는 다국어 도입 때 쓰도록 주석으로 함께 적는다.
class SignupStrings {
  SignupStrings._();

  /// EN: This email is already registered
  static const emailTakenTitle = '이미 가입된 이메일입니다';

  /// EN: Log in with this email or reset your password.
  static const emailTakenBody = '이 이메일로 로그인하거나 비밀번호를 재설정해 주세요.';

  /// EN: Log in
  static const goLogin = '로그인하기';

  /// EN: Forgot password
  static const goReset = '비밀번호 찾기';

  /// EN: Close
  static const close = '닫기';

  /// EN: This is taking longer than usual. Try logging in first in a moment.
  static const timeout = '응답이 늦어지고 있어요. 잠시 후 로그인을 먼저 시도해 보세요.';

  /// EN: Your verification has expired. Please request a new code. (#171)
  static const verificationExpired = '인증이 만료됐어요. 인증번호를 다시 받아 주세요.';

  /// EN: Your account has been created!
  static const success = '회원가입이 완료되었습니다!';
}

/// 이메일 비교용 정규화. 서버(normalizeEmail)와 같은 규칙: 앞뒤 공백 제거 + 소문자.
String normalizeSignupEmail(String raw) => raw.trim().toLowerCase();

/// 회원가입 요청 실패 분류.
enum SignupFailure {
  /// 이미 가입된 이메일 (409)
  emailTaken,

  /// 이메일 인증이 만료·미완료 (400 EMAIL_NOT_VERIFIED, #171) — 인증부터 다시
  notVerified,

  /// 응답 시간 초과 — 서버에서는 가입이 끝났을 수 있다
  timeout,

  /// 그 밖의 오류 (메시지는 [signupErrorMessage])
  other,
}

SignupFailure classifySignupFailure(Object error) {
  if (error is DioException) {
    final res = error.response;
    if (res?.statusCode == 409) {
      // code가 없는 409(옛 서버)도 가입 API에서는 이메일 중복뿐이라 같은 안내로 처리한다.
      return SignupFailure.emailTaken;
    }
    final data = res?.data;
    if (res?.statusCode == 400 &&
        data is Map &&
        data['code'] == kEmailNotVerifiedCode) {
      return SignupFailure.notVerified;
    }
    if (error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return SignupFailure.timeout;
    }
  }
  return SignupFailure.other;
}

/// 사용자에게 보여 줄 문구. 원시 예외 문자열("DioException …")은 절대 내보내지 않는다.
String signupErrorMessage(Object error) {
  switch (classifySignupFailure(error)) {
    case SignupFailure.emailTaken:
      return SignupStrings.emailTakenTitle;
    case SignupFailure.notVerified:
      return SignupStrings.verificationExpired;
    case SignupFailure.timeout:
      return SignupStrings.timeout;
    case SignupFailure.other:
      final ApiError e = ApiErrorClassifier.from(error);
      return e.message;
  }
}
