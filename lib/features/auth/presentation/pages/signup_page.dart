import 'dart:async';
import 'package:dio/dio.dart' show Options;
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/services/analytics/analytics_service.dart';
import '../../../../core/services/api_client.dart';
import '../../../legal/presentation/pages/privacy_policy_page.dart';
import '../../../legal/presentation/pages/terms_of_service_page.dart';
import '../otp_send_error.dart';
import '../signup_error.dart';
import 'forgot_password_page.dart';

/// 앱의 회원가입 화면을 담당하는 페이지입니다.
///
/// 주요 기능:
/// - 이메일 인증 (OTP 발송 및 검증)
/// - 설정할 비밀번호, 닉네임 입력 폼
/// - 기존 계정으로 돌아가는 로그인 링크
///
/// 로그인 화면으로 돌아갈 때(가입 성공, "이미 가입된 이메일" 안내의 로그인하기)
/// 이메일 문자열을 pop 결과로 넘긴다. 로그인 화면은 그 값으로 이메일 칸을 채운다. (#170)
class SignupPage extends StatefulWidget {
  const SignupPage({super.key});

  @override
  State<SignupPage> createState() => _SignupPageState();
}

class _SignupPageState extends State<SignupPage> {
  @override
  void initState() {
    super.initState();
    AnalyticsService.instance.logScreen(AnalyticsScreens.signUp);
  }

  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _otpController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _passwordConfirmController =
      TextEditingController();
  final TextEditingController _nicknameController = TextEditingController();

  // 상태 변수
  bool _isCodeSent = false;
  bool _isEmailVerified = false;
  bool _isLoading = false;

  // 타이머 관련 변수
  Timer? _timer;
  int _remainingTime = 180; // 3분

  // 비밀번호 보이기/숨기기
  bool _isPasswordVisible = false;
  bool _isPasswordConfirmVisible = false;

  // 이용약관 + 개인정보처리방침 동의 (회원가입 필수)
  bool _agreedToTerms = false;

  @override
  void dispose() {
    _emailController.dispose();
    _otpController.dispose();
    _passwordController.dispose();
    _passwordConfirmController.dispose();
    _nicknameController.dispose();
    _timer?.cancel();
    super.dispose();
  }

  /// 타이머 시작
  void _startTimer() {
    _timer?.cancel();
    setState(() {
      _remainingTime = 180;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        if (_remainingTime > 0) {
          _remainingTime--;
        } else {
          _timer?.cancel();
        }
      });
    });
  }

  /// 타이머 문자열 반환 (분:초)
  String get _formattedTime {
    int minutes = _remainingTime ~/ 60;
    int seconds = _remainingTime % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  /// 이메일 검증 및 OTP 전송
  ///
  /// strike_log_api 연동하여 이메일 OTP 전송
  Future<void> _sendOtpCode() async {
    // #170: 같은 프레임 연타로 두 번 호출되는 것을 막는다.
    if (_isLoading) return;
    String email = normalizeSignupEmail(_emailController.text);
    if (email.isEmpty || !email.contains('@')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('올바른 이메일 주소를 입력해주세요.')),
      );
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final dio = ApiClient().dio;
      final response = await dio.post('/email/send-otp', data: {'email': email});

      if (response.statusCode == 200 || response.statusCode == 201) {
        if (!mounted) return;
        setState(() {
          _isCodeSent = true;
          _isLoading = false;
        });
        _startTimer();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(otpSentMessage(response.data))),
          );
        }
      } else {
        throw Exception('서버 응답 오류');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        // #247: 서버 503 문구를 접두어 없이 한 번만, 시간 초과는 OTP 전용 안내.
        SnackBar(content: Text(otpSendErrorMessage(e))),
      );
    }
  }

  /// 입력된 OTP 코드 확인
  ///
  /// strike_log_api 연동하여 OTP 검증
  Future<void> _verifyOtp() async {
    if (_isLoading) return;
    String email = normalizeSignupEmail(_emailController.text);
    String otpCode = _otpController.text.trim();

    if (otpCode.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('6자리 인증번호를 모두 입력해주세요.')),
      );
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final dio = ApiClient().dio;
      final response = await dio.post('/email/verify-otp', data: {
        'email': email,
        'code': otpCode,
      });

      if (response.statusCode == 200) {
        _timer?.cancel();
        if (!mounted) return;
        setState(() {
          _isEmailVerified = true;
          _isLoading = false;
        });

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('이메일 인증이 완료되었습니다. 나머지 정보를 입력해주세요.')),
          );
        }
      } else {
        throw Exception('서버 응답 오류');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('인증번호가 일치하지 않거나 만료되었습니다.')),
      );
    }
  }

  /// 최종 회원가입 처리
  ///
  /// strike_log_api 연동하여 회원가입 진행
  Future<void> _signUp() async {
    // #170: 버튼 비활성화는 다음 프레임에 적용되므로, 진행 중이면 여기서 한 번 더 막는다.
    if (_isLoading) return;
    if (!_isEmailVerified) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('먼저 이메일 인증을 완료해주세요.')),
      );
      return;
    }

    if (!_agreedToTerms) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('이용약관과 개인정보처리방침에 동의해주세요.')),
      );
      return;
    }

    String email = normalizeSignupEmail(_emailController.text);
    String password = _passwordController.text.trim();
    String passwordConfirm = _passwordConfirmController.text.trim();
    String nickname = _nicknameController.text.trim();

    if (password.isEmpty || password.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('비밀번호는 8자 이상 입력해주세요.')),
      );
      return;
    }

    if (password != passwordConfirm) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('비밀번호가 일치하지 않습니다.')),
      );
      return;
    }

    if (nickname.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('닉네임을 입력해주세요.')),
      );
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final dio = ApiClient().dio;
      final response = await dio.post(
        '/users/signup',
        data: {
          'email': email,
          'password': password,
          'nickname': nickname,
          // #171: 서버가 verify-otp를 통과한 같은 코드인지 확인하고 1회 소비한다.
          // 인증 뒤 코드 입력칸은 숨겨지지만 컨트롤러 값은 남아 있다.
          'code': _otpController.text.trim(),
        },
        // 비밀번호 해시·세션 생성으로 기본 10초보다 오래 걸릴 수 있다.
        // 앱만 시간 초과로 실패하고 서버는 가입을 끝내 재시도가 409가 되는 일을 줄인다. (#170)
        options: Options(receiveTimeout: const Duration(seconds: 30)),
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        // 퍼널: 계정 생성 성공 1회당 1번. 실패·재시도는 기록하지 않는다.
        unawaited(AnalyticsService.instance
            .logEvent(AnalyticsEvents.signUp, {AnalyticsParams.method: 'email'}));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text(SignupStrings.success)),
          );
          Navigator.pop(context, email); // 로그인 페이지로 이동 (이메일 미리 채움)
        }
      } else {
        throw Exception('회원가입 실패: 서버 응답 오류');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
      final failure = classifySignupFailure(e);
      if (failure == SignupFailure.emailTaken) {
        await _showEmailTakenDialog(email);
        return;
      }
      if (failure == SignupFailure.notVerified) {
        // #171: 인증이 만료·소비됨 → 인증번호 받기부터 다시. 입력한 비밀번호·닉네임은 유지한다.
        _timer?.cancel();
        setState(() {
          _isEmailVerified = false;
          _isCodeSent = false;
          _otpController.clear();
          _remainingTime = 180;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(SignupStrings.verificationExpired)),
        );
        return;
      }
      // 원시 예외 문자열("DioException …")은 보여 주지 않는다. (#170)
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(signupErrorMessage(e))),
      );
    }
  }

  /// 409 "이미 가입된 이메일" 안내. 로그인하기 / 비밀번호 찾기 / 닫기. (#170)
  Future<void> _showEmailTakenDialog(String email) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(SignupStrings.emailTakenTitle),
        content: const Text(SignupStrings.emailTakenBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'close'),
            child: const Text(SignupStrings.close),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'reset'),
            child: const Text(SignupStrings.goReset),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'login'),
            child: const Text(SignupStrings.goLogin),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'login') {
      Navigator.pop(context, email);
    } else if (choice == 'reset') {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const ForgotPasswordPage()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final backgroundColor = AppColors.backgroundDark;
    const textColor = Colors.white;
    final subTextColor = AppColors.textSecondaryDark;
    final inputBgColor = AppColors.surfaceDark;
    final borderColor = const Color(0xFF333842);
    final primaryColor = AppColors.primary;

    return Scaffold(
      backgroundColor: backgroundColor,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            children: [
              // 상단 앱바
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Symbols.arrow_back),
                      color: textColor,
                    ),
                    Expanded(
                      child: Text(
                        '회원가입',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: textColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
              ),

              // 로고 및 타이틀
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 32),
                child: Column(
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: primaryColor,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Icon(
                        Symbols.flag, // 임시 로고 아이콘
                        color: Colors.white,
                        size: 32,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'STRIKE LOG',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        color: textColor,
                        letterSpacing: 2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '볼링의 즐거움을 기록하세요',
                      style: TextStyle(
                        fontSize: 14,
                        color: subTextColor,
                      ),
                    ),
                  ],
                ),
              ),

              // 폼 입력 영역
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 이메일
                    const Padding(
                      padding: EdgeInsets.only(left: 4, bottom: 8),
                      child: Text(
                        '이메일',
                        style: TextStyle(color: textColor, fontSize: 13),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: _buildInputField(
                            controller: _emailController,
                            hint: 'example@email.com',
                            inputType: TextInputType.emailAddress,
                            inputBgColor: inputBgColor,
                            borderColor: borderColor,
                            textColor: textColor,
                            hintColor: subTextColor,
                            enabled: !_isEmailVerified,
                          ),
                        ),
                        if (!_isEmailVerified) ...[
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 52,
                            child: ElevatedButton(
                              onPressed: _isLoading ? null : _sendOtpCode,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF152243),
                                foregroundColor: const Color(0xFF3B72FF),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                elevation: 0,
                              ),
                              child: Text(
                                _isCodeSent ? '재전송' : '인증번호 전송',
                                style:
                                    const TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ),
                        ] else ...[
                          const SizedBox(width: 12),
                          const Icon(
                            Symbols.check_circle,
                            color: Color(0xFF03C75A), // 네이버 초록색과 유사한 성공 컬러
                            size: 28,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),

                    // 인증번호 (인증 성공 전/후 로직 유지, UI 스타일링)
                    if (!_isEmailVerified && _isCodeSent)
                      Container(
                        height: 52,
                        decoration: BoxDecoration(
                          color: inputBgColor,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: borderColor),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _otpController,
                                style: const TextStyle(color: textColor),
                                keyboardType: TextInputType.number,
                                maxLength: 6,
                                decoration: InputDecoration(
                                  hintText: '인증번호 6자리',
                                  hintStyle: TextStyle(color: subTextColor),
                                  counterText: '',
                                  border: InputBorder.none,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 16),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(right: 16),
                              child: Row(
                                children: [
                                  Text(
                                    _formattedTime,
                                    style: TextStyle(
                                      color: primaryColor,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  GestureDetector(
                                    onTap: _isLoading ? null : _verifyOtp,
                                    child: const Text(
                                      '확인',
                                      style: TextStyle(
                                        color: textColor,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (!_isEmailVerified && _isCodeSent)
                      const SizedBox(height: 16),

                    // 비밀번호
                    const Padding(
                      padding: EdgeInsets.only(left: 4, bottom: 8),
                      child: Text(
                        '비밀번호',
                        style: TextStyle(color: textColor, fontSize: 13),
                      ),
                    ),
                    _buildInputField(
                      controller: _passwordController,
                      hint: '8자 이상 입력해주세요',
                      isPassword: true,
                      isVisible: _isPasswordVisible,
                      onVisibilityToggle: () {
                        setState(() {
                          _isPasswordVisible = !_isPasswordVisible;
                        });
                      },
                      inputBgColor: inputBgColor,
                      borderColor: borderColor,
                      textColor: textColor,
                      hintColor: subTextColor,
                    ),
                    const SizedBox(height: 16),

                    // 비밀번호 확인
                    const Padding(
                      padding: EdgeInsets.only(left: 4, bottom: 8),
                      child: Text(
                        '비밀번호 확인',
                        style: TextStyle(color: textColor, fontSize: 13),
                      ),
                    ),
                    _buildInputField(
                      controller: _passwordConfirmController,
                      hint: '비밀번호를 한 번 더 입력해주세요',
                      isPassword: true,
                      isVisible: _isPasswordConfirmVisible,
                      onVisibilityToggle: () {
                        setState(() {
                          _isPasswordConfirmVisible =
                              !_isPasswordConfirmVisible;
                        });
                      },
                      inputBgColor: inputBgColor,
                      borderColor: borderColor,
                      textColor: textColor,
                      hintColor: subTextColor,
                    ),
                    const SizedBox(height: 16),

                    // 닉네임
                    const Padding(
                      padding: EdgeInsets.only(left: 4, bottom: 8),
                      child: Text(
                        '닉네임',
                        style: TextStyle(color: textColor, fontSize: 13),
                      ),
                    ),
                    _buildInputField(
                      controller: _nicknameController,
                      hint: '닉네임을 입력해주세요',
                      inputBgColor: inputBgColor,
                      borderColor: borderColor,
                      textColor: textColor,
                      hintColor: subTextColor,
                    ),
                    const SizedBox(height: 24),

                    // 약관/개인정보 동의 (필수)
                    _buildTermsAgreement(textColor, subTextColor, primaryColor),
                    const SizedBox(height: 20),

                    // 가입하기 버튼
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        onPressed: (_isEmailVerified &&
                                _agreedToTerms &&
                                !_isLoading)
                            ? _signUp
                            : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primaryColor,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor:
                              primaryColor.withValues(alpha:0.5),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 0,
                        ),
                        child: _isLoading
                            ? const CircularProgressIndicator(
                                color: Colors.white)
                            : const Text(
                                '가입하기',
                                style: TextStyle(
                                    fontSize: 16, fontWeight: FontWeight.bold),
                              ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 48),

              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '이미 계정이 있으신가요?',
                    style: TextStyle(color: subTextColor, fontSize: 13),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Text(
                      '로그인',
                      style: TextStyle(
                        color: primaryColor,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 48),
            ],
          ),
        ),
      ),
    );
  }

  /// 약관/개인정보 동의 체크박스 + 인라인 링크.
  /// 약관/개인정보처리방침 텍스트를 탭하면 해당 페이지로 push.
  Widget _buildTermsAgreement(
    Color textColor,
    Color subColor,
    Color primaryColor,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 24,
          height: 24,
          child: Checkbox(
            value: _agreedToTerms,
            onChanged: (v) => setState(() => _agreedToTerms = v ?? false),
            activeColor: primaryColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '(필수) ',
                style: TextStyle(color: subColor, fontSize: 12),
              ),
              GestureDetector(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const TermsOfServicePage(),
                  ),
                ),
                child: Text(
                  '이용약관',
                  style: TextStyle(
                    color: primaryColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.underline,
                    decorationColor: primaryColor,
                  ),
                ),
              ),
              Text(' 및 ', style: TextStyle(color: subColor, fontSize: 12)),
              GestureDetector(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const PrivacyPolicyPage(),
                  ),
                ),
                child: Text(
                  '개인정보처리방침',
                  style: TextStyle(
                    color: primaryColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.underline,
                    decorationColor: primaryColor,
                  ),
                ),
              ),
              Text(
                '에 동의합니다.',
                style: TextStyle(color: subColor, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 스크린샷 룩앤필에 맞춘 범용 텍스트 필드 빌더
  Widget _buildInputField({
    required TextEditingController controller,
    required String hint,
    required Color inputBgColor,
    required Color borderColor,
    required Color textColor,
    required Color hintColor,
    bool isPassword = false,
    bool isVisible = false,
    VoidCallback? onVisibilityToggle,
    TextInputType? inputType,
    bool enabled = true,
  }) {
    return SizedBox(
      height: 52,
      child: TextField(
        controller: controller,
        obscureText: isPassword && !isVisible,
        keyboardType: inputType,
        enabled: enabled,
        style: TextStyle(color: textColor),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: hintColor),
          filled: true,
          fillColor: inputBgColor,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: borderColor),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: borderColor),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFF1A5CFF), width: 1.5),
          ),
          suffixIcon: isPassword
              ? IconButton(
                  icon: Icon(
                    isVisible ? Symbols.visibility : Symbols.visibility_off,
                    color: hintColor,
                  ),
                  onPressed: onVisibilityToggle,
                )
              : null,
        ),
      ),
    );
  }
}
