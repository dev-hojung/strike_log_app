import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/widgets/main_container.dart';
import '../../../../core/services/analytics/analytics_service.dart';
import '../../../../core/services/analytics/funnel_tracker.dart';
import '../../../../core/services/api_client.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../core/services/auth_session.dart';
import '../../../../core/services/fcm_service.dart';
import '../../../../core/services/session_manager.dart';
import '../../../../core/services/unread_notifications_service.dart';
import '../../../../core/services/user_profile_cache.dart';
import '../../../badges/data/services/badges_api_service.dart';
import '../../../system_notices/data/services/system_notices_service.dart';
import 'forgot_password_page.dart';
import 'signup_page.dart';

/// 앱의 로그인 화면을 담당하는 페이지입니다.
///
/// 주요 기능:
/// - 이메일 및 비밀번호 입력 폼
/// - 소셜 로그인 (카카오, 네이버, 애플) 버튼
/// - 배경 이미지 및 오버레이 디자인
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  /// 현재 로그인 화면이 표시 중인지 여부.
  /// onUnauthorized가 이미 로그인 화면일 때 LoginPage를 다시 push해
  /// 화면이 이중 렌더되는 것을 막기 위한 플래그.
  static bool isActive = false;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  /// 아이디 저장 체크박스 상태 + 저장 키.
  /// 체크 시 마지막 로그인 이메일을 기억해 다음 진입 때 입력란을 미리 채워준다.
  static const String _kRememberFlagKey = 'login_remember_email_v1';
  static const String _kRememberedEmailKey = 'login_remembered_email_v1';

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _isLoading = false;
  bool _rememberEmail = false;
  bool _pwVisible = false;

  @override
  void initState() {
    super.initState();
    LoginPage.isActive = true;
    AnalyticsService.instance.logScreen(AnalyticsScreens.login);
    _loadRememberedEmail();
    // 시스템 공지 모달 — 로그인 전에도 호출 가능한 public endpoint를 사용.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        SystemNoticesService.instance.maybeShowAll(context);
      }
    });
  }

  Future<void> _loadRememberedEmail() async {
    final prefs = await SharedPreferences.getInstance();
    final remember = prefs.getBool(_kRememberFlagKey) ?? false;
    final savedEmail = prefs.getString(_kRememberedEmailKey);
    if (!mounted) return;
    setState(() {
      _rememberEmail = remember;
      if (remember && savedEmail != null && savedEmail.isNotEmpty) {
        _emailController.text = savedEmail;
      }
    });
  }

  @override
  void dispose() {
    LoginPage.isActive = false;
    _scrollController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// 로그인 직후 프로필을 가져와 로컬 캐시에 저장.
  /// 네트워크 실패해도 로그인 흐름을 방해하지 않도록 조용히 흡수.
  Future<void> _prefetchProfile(String userId) async {
    try {
      final res = await ApiClient().dio.get('/users/$userId');
      final data = res.data;
      if (data is Map) {
        await UserProfileCache.save(Map<String, dynamic>.from(data));
      }
    } catch (e, st) {
      // 로그인 흐름은 막지 않지만 실패는 관측 가능하게.
      AppLogger.captureError(e, stackTrace: st, context: 'login.prefetchProfile');
    }
  }

  /// 이메일/비밀번호 로그인 API 호출
  Future<void> _login() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();

    if (email.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('이메일과 비밀번호를 입력해주세요.')),
      );
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      // 이전 세션 잔여물 제거 (static 캐시·토큰·프로필)
      await SessionManager.clearAll();

      final dio = ApiClient().dio;
      final response = await dio.post('/users/login', data: {
        'email': email,
        'password': password,
      });

      if (response.statusCode == 200 || response.statusCode == 201) {
        // 응답 스키마: { access_token, user: { id, email, nickname, ... } }
        // 서버 재시작/구버전 등으로 Map이 아닌 응답이 오면 실패로 간주.
        final raw = response.data;
        if (raw is! Map) {
          throw Exception('예상치 못한 응답 형식입니다. 서버를 확인해주세요.');
        }
        final data = Map<String, dynamic>.from(raw);
        final accessToken = data['access_token'] as String?;
        final userMap = data['user'] is Map
            ? Map<String, dynamic>.from(data['user'] as Map)
            : data; // 레거시 호환: user 객체를 루트에 바로 돌려주는 경우

        final userId = userMap['id'];
        final nickname = userMap['nickname'];

        // JWT 먼저 저장해야 이후 요청에 Authorization 헤더가 부착됨.
        // #124: 새 서버는 refresh_token도 준다 → 보안 저장소에 함께 저장(옛 서버면 access만).
        if (accessToken != null && accessToken.isNotEmpty) {
          await AuthSession.saveLoginResponse(data);
          // 직전 세션의 401 가드를 해제하여 새 세션에서 재무장될 수 있도록 한다.
          ApiClient.resetUnauthorizedGuard();
        }

        if (userId != null) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('user_id', userId.toString());
          if (nickname != null) {
            await prefs.setString('nickname', nickname.toString());
          }
          // 아이디 저장 토글 반영: 켜져 있으면 이메일 저장, 꺼져 있으면 제거.
          await prefs.setBool(_kRememberFlagKey, _rememberEmail);
          if (_rememberEmail) {
            await prefs.setString(_kRememberedEmailKey, email);
          } else {
            await prefs.remove(_kRememberedEmailKey);
          }
          // 퍼널: 사용자가 직접 로그인 성공한 경우만 (자동 로그인 제외).
          await FunnelTracker.instance.onLogin(userId.toString());
          unawaited(AnalyticsService.instance
              .logEvent(AnalyticsEvents.login, {AnalyticsParams.method: 'email'}));
          unawaited(FcmService.instance.syncTokenToServer(userId.toString()));
          unawaited(_prefetchProfile(userId.toString()));
          unawaited(UnreadNotificationsService.instance.refresh());
          // 출석 체크 — 로그인이 곧 앱 접속이므로 streak를 위해 기록.
          unawaited(BadgesApiService().checkIn().catchError(
                (e) => AppLogger.info('checkIn failed(login): $e'),
              ));
        }

        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const MainContainer()),
          );
        }
      } else {
        throw Exception('서버 응답 오류');
      }
    } catch (e) {
      if (mounted) {
        String errorMessage = '로그인에 실패했습니다. 이메일 또는 비밀번호를 확인해주세요.';
        if (e is DioException) {
          final data = e.response?.data;
          if (data is Map && data['message'] is String) {
            errorMessage = data['message'] as String;
          }
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(errorMessage)),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundDark,
      body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                controller: _scrollController,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                  const SizedBox(height: 48),

                  // 로고 섹션
                  Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.primary.withValues(alpha: 0.3),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Symbols.sports_score,
                      color: Colors.white,
                      size: 48,
                      fill: 1.0,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'STRIKE LOG',
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                      letterSpacing: -0.5,
                    ),
                  ),
                  Text(
                    '볼링의 즐거움을 기록하세요',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                      color: AppColors.primary.withValues(alpha: 0.9),
                    ),
                  ),

                  const SizedBox(height: 40),

                  // 로그인 폼
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(left: 4, bottom: 6),
                        child: Text(
                          '이메일',
                          style: TextStyle(
                            color: Color(0xFFCBD5E1), // slate-300
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                                          TextField(
                                            controller: _emailController,
                                            style: const TextStyle(color: Colors.white),                        decoration: InputDecoration(
                          hintText: 'email@example.com',
                          hintStyle: const TextStyle(
                              color: Color(0xFF64748B)), // slate-500
                          filled: true,
                          fillColor: const Color(0xFF1E293B)
                              .withValues(alpha: 0.5), // slate-800/50
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 16),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                                color: Color(0xFF334155)), // slate-700
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                                color: Color(0xFF334155)), // slate-700
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                                color: AppColors.primary, width: 2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Padding(
                        padding: EdgeInsets.only(left: 4, bottom: 6),
                        child: Text(
                          '비밀번호',
                          style: TextStyle(
                            color: Color(0xFFCBD5E1), // slate-300
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                                          TextField(
                                            controller: _passwordController,
                                            obscureText: !_pwVisible,
                                            style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          hintText: '••••••••',
                          hintStyle: const TextStyle(
                              color: Color(0xFF64748B)), // slate-500
                          filled: true,
                          fillColor: const Color(0xFF1E293B)
                              .withValues(alpha: 0.5), // slate-800/50
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 16),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                                color: Color(0xFF334155)), // slate-700
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                                color: Color(0xFF334155)), // slate-700
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                                color: AppColors.primary, width: 2),
                          ),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _pwVisible
                                  ? Symbols.visibility_off
                                  : Symbols.visibility,
                              color: const Color(0xFF64748B),
                            ),
                            onPressed: () =>
                                setState(() => _pwVisible = !_pwVisible),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      // 아이디 저장 체크박스
                      InkWell(
                        onTap: () =>
                            setState(() => _rememberEmail = !_rememberEmail),
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 4),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 22,
                                height: 22,
                                child: Checkbox(
                                  value: _rememberEmail,
                                  onChanged: (v) => setState(
                                      () => _rememberEmail = v ?? false),
                                  activeColor: AppColors.primary,
                                  side: const BorderSide(
                                      color: Color(0xFF64748B), width: 1.5),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                              const SizedBox(width: 10),
                              const Text(
                                '아이디 저장',
                                style: TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                                          SizedBox(
                                            width: double.infinity,
                                            height: 56,
                                            child: ElevatedButton(
                                              onPressed: _isLoading ? null : _login,
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor: AppColors.primary,
                                                foregroundColor: Colors.white,
                                                disabledBackgroundColor: AppColors.primary.withValues(alpha: 0.5),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius: BorderRadius.circular(12),
                                                ),
                                                elevation: 4,
                                                shadowColor: AppColors.primary.withValues(alpha: 0.2),
                                              ),
                                              child: _isLoading 
                                                  ? const SizedBox(
                                                      width: 24,
                                                      height: 24,
                                                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                                    )
                                                  : const Text(
                                                      '로그인',
                                                      style: TextStyle(
                                                        fontSize: 18,
                                                        fontWeight: FontWeight.bold,
                                                      ),
                                                    ),
                                            ),
                                          ),                    ],
                  ),

                  const SizedBox(height: 16),

                  // 비밀번호 찾기 링크
                  Center(
                    child: TextButton(
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const ForgotPasswordPage(),
                          ),
                        );
                      },
                      child: const Text(
                        '비밀번호를 잊으셨나요?',
                        style: TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 13,
                          decoration: TextDecoration.underline,
                          decorationColor: Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // 회원가입 링크
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text(
                        '계정이 없으신가요?',
                        style:
                            TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (context) => const SignupPage()),
                          ).then((result) {
                            // #170: 가입 화면이 이메일을 넘기면 이메일 칸을 채운다.
                            if (mounted && result is String && result.isNotEmpty) {
                              _emailController.text = result;
                              _passwordController.clear();
                            }
                            // 회원가입 페이지에서 돌아올 때 스크롤 상단으로 초기화
                            if (mounted && _scrollController.hasClients) {
                              _scrollController.animateTo(
                                0.0,
                                duration: const Duration(milliseconds: 300),
                                curve: Curves.easeOut,
                              );
                            }
                          });
                        },
                        child: const Text(
                          '회원가입',
                          style: TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 80), // 하단 여백
                ],
              ),
            ),
          ),
      ),
    );
  }

}
