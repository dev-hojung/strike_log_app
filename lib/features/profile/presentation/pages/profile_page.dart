import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/services/ads_service.dart';
import '../../../../core/services/api_client.dart';
import '../../../../core/widgets/ad_diagnostics_page.dart';
import '../../../../core/services/app_logger.dart';
import '../../../../core/services/auth_session.dart';
import '../../../../core/services/fcm_service.dart';
import '../../../../core/services/image_upload_service.dart';
import '../../../../core/services/session_manager.dart';
import '../../../../core/services/user_profile_cache.dart';
import '../../../../core/widgets/avatar_image.dart';
import '../../../auth/presentation/pages/login_page.dart';
import '../../../group/data/services/group_creation_requests_service.dart';
import '../../../group/presentation/pages/admin_creation_requests_page.dart';
import 'account_settings_page.dart';
import '../../../help/presentation/pages/help_page.dart';
import '../../../legal/presentation/pages/privacy_policy_page.dart';

/// 프로필 화면을 나타내는 페이지입니다.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  Map<String, dynamic>? _profile;
  bool _fetchFailed = false;
  bool _isUploadingImage = false;

  /// 관리자 전용: 미처리(PENDING) 클럽 생성 신청 건수 (#123). 0이면 표시 안 함.
  int _pendingCreationCount = 0;

  @override
  void initState() {
    super.initState();
    // 메모리 캐시에서 동기 즉시 로드 → 첫 build부터 값 표시
    _profile = UserProfileCache.cached;
    // 백그라운드에서 최신화
    _fetchProfile();
  }

  Future<void> _fetchProfile() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getString('user_id');
      if (userId == null) return;

      final response = await ApiClient().dio.get('/users/$userId');
      final data = response.data;
      if (data is Map) {
        final profile = Map<String, dynamic>.from(data);
        await UserProfileCache.save(profile);
        if (mounted) {
          setState(() {
            _profile = profile;
            _fetchFailed = false;
          });
        }
        if (profile['is_platform_admin'] == true) {
          await _loadPendingCreationCount();
        }
      }
    } catch (e, st) {
      AppLogger.captureError(e, stackTrace: st, context: 'profile.fetch');
      if (mounted && _profile == null) {
        setState(() => _fetchFailed = true);
      }
    }
  }

  /// 관리자 도구 타일에 표시할 미처리 신청 건수. 실패하면 0(표시 안 함).
  Future<void> _loadPendingCreationCount() async {
    try {
      final pending =
          await GroupCreationRequestsService().listForAdmin(status: 'pending');
      if (mounted) setState(() => _pendingCreationCount = pending.length);
    } on CreationRequestsLoadException catch (e, st) {
      // 배지는 0(표시 안 함)으로 두고, 원인 추적용으로 오류만 남긴다 (#168).
      if (!e.isUnauthorized) {
        AppLogger.captureError(e,
            stackTrace: st, context: 'profile.pending_creation_count');
      }
      if (mounted) setState(() => _pendingCreationCount = 0);
    }
  }

  /// 아바타 탭 시 ActionSheet → 갤러리/카메라 선택 → 압축 → Storage 업로드 → PATCH.
  Future<void> _pickAndUploadProfileImage() async {
    if (_isUploadingImage) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: isDark ? AppColors.surfaceDark : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Symbols.photo_library),
              title: const Text('갤러리에서 선택'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Symbols.close),
              title: const Text('취소'),
              onTap: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;

    setState(() => _isUploadingImage = true);
    try {
      final picked = await ImageUploadService.pickImage(source: source);
      if (picked == null) {
        if (mounted) setState(() => _isUploadingImage = false);
        return;
      }

      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getString('user_id');
      if (userId == null) {
        if (mounted) setState(() => _isUploadingImage = false);
        return;
      }

      final dataUri = await ImageUploadService.toBase64DataUri(picked);
      if (dataUri.length > ImageUploadService.maxDataUriLength) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('이미지가 너무 큽니다. 더 작은 사진을 선택해주세요.'),
            ),
          );
        }
        return;
      }

      // 백엔드는 profile_image_url 컬럼(LONGTEXT)에 Data URI 그대로 저장.
      await ApiClient().dio.patch('/users/$userId', data: {
        'profile_image_url': dataUri,
      });
      await _fetchProfile();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('프로필 사진을 변경했어요.')),
        );
      }
    } catch (e, st) {
      AppLogger.captureError(e, stackTrace: st, context: 'profile_image_upload');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('프로필 사진 변경에 실패했어요. 잠시 후 다시 시도해주세요.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploadingImage = false);
    }
  }

  Future<void> _logout() async {
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('user_id');
    if (userId != null) {
      await FcmService.instance.clearTokenOnServer(userId);
    }
    // #124: 서버의 이 기기 refresh 세션 폐기 (best-effort, 최대 3초). 실패해도 로그아웃은 진행.
    await AuthSession.instance.logoutRemote();
    // 세션 관련 모든 로컬 상태를 일괄 정리 (대시보드 static 캐시 포함)
    await SessionManager.clearAll();

    if (mounted) {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const LoginPage()),
        (route) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor =
        isDark ? AppColors.backgroundDark : AppColors.backgroundLight;
    final surfaceColor = isDark ? AppColors.surfaceDark : AppColors.surfaceLight;
    final textColor = isDark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight;
    final secondaryTextColor =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final borderColor = isDark ? Colors.grey[800]! : Colors.grey[200]!;

    final nickname = _profile?['nickname'] ?? '';
    final email = _profile?['email'] ?? '';
    final profileImageUrl = _profile?['profile_image_url'];
    final createdAtRaw =
        DateTime.tryParse(_profile?['created_at']?.toString() ?? '');
    final createdAt = createdAtRaw != null
        ? DateFormat('yyyy년 MM월 dd일').format(createdAtRaw)
        : '';

    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: AppBar(
        backgroundColor: surfaceColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        automaticallyImplyLeading: false,
        centerTitle: true,
        actions: [
          // UMP: 동의 대상 지역(EEA·영국 등)에서만 "광고 개인정보 설정" 노출
          FutureBuilder<bool>(
            future: AdsService.instance.privacyOptionsRequired(),
            builder: (context, snap) => snap.data == true
                ? IconButton(
                    tooltip: '광고 개인정보 설정',
                    icon: Icon(Symbols.privacy_tip, color: textColor),
                    onPressed: () => AdsService.instance.showPrivacyOptions(),
                  )
                : const SizedBox.shrink(),
          ),
          // debug/profile 빌드 전용 광고 진단(S-D). release에는 진입점이 없다.
          if (AdDiagnosticsPage.available)
            IconButton(
              tooltip: 'Ad diagnostics (debug)',
              icon: Icon(Symbols.bug_report, color: textColor),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AdDiagnosticsPage()),
              ),
            ),
        ],
        title: Text(
          '프로필',
          style: TextStyle(
            color: textColor,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: _fetchFailed && _profile == null
          ? _buildErrorRetry(textColor, secondaryTextColor)
          : SingleChildScrollView(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 448),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildProfileSection(
                          nickname, email, profileImageUrl, createdAt,
                          textColor, secondaryTextColor, surfaceColor,
                        ),
                        const SizedBox(height: 32),
                        _buildSettingsList(surfaceColor, textColor, secondaryTextColor, borderColor),
                        const SizedBox(height: 100),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  /// 프로필 로드 실패 + 캐시 없을 때의 빈 상태.
  Widget _buildErrorRetry(Color textColor, Color secondaryColor) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Symbols.cloud_off, size: 64, color: secondaryColor),
            const SizedBox(height: 16),
            Text(
              '프로필을 불러오지 못했습니다',
              style: TextStyle(
                color: textColor,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '네트워크 상태를 확인한 뒤 다시 시도해주세요.',
              style: TextStyle(color: secondaryColor, fontSize: 13),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: () {
                setState(() => _fetchFailed = false);
                _fetchProfile();
              },
              icon: const Icon(Symbols.refresh),
              label: const Text('다시 시도'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileSection(
    String nickname, String email, String? profileImageUrl, String createdAt,
    Color textColor, Color secondaryTextColor, Color surfaceColor,
  ) {
    return Column(
      children: [
        GestureDetector(
          onTap: _isUploadingImage ? null : _pickAndUploadProfileImage,
          child: Stack(
            alignment: Alignment.bottomRight,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.grey[300],
                  border: Border.all(color: surfaceColor, width: 4),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.1),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: ClipOval(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AvatarImage(
                        url: profileImageUrl,
                        fallback: Icon(Symbols.person,
                            size: 48, color: Colors.grey[500]),
                      ),
                      if (_isUploadingImage)
                        Container(
                          color: Colors.black.withValues(alpha: 0.45),
                          child: const Center(
                            child: SizedBox(
                              width: 28,
                              height: 28,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2.5,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: surfaceColor, width: 2),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.1),
                      blurRadius: 2,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: const Icon(Symbols.photo_camera, color: Colors.white, size: 16),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          nickname,
          style: TextStyle(
            color: textColor,
            fontSize: 24,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          email,
          style: TextStyle(
            color: secondaryTextColor,
            fontSize: 14,
          ),
        ),
        if (createdAt.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            '가입일: $createdAt',
            style: TextStyle(
              color: secondaryTextColor.withValues(alpha: 0.7),
              fontSize: 12,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSettingsList(
      Color surfaceColor, Color textColor, Color secondaryTextColor, Color borderColor) {
    final isAdmin = _profile?['is_platform_admin'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isAdmin) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              '관리자 도구',
              style: TextStyle(
                color: secondaryTextColor,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: surfaceColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: _buildSettingsTile(
              '클럽 생성 신청 관리',
              Symbols.admin_panel_settings,
              textColor,
              secondaryTextColor,
              borderColor,
              isLast: true,
              badgeCount: _pendingCreationCount,
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const AdminCreationRequestsPage(),
                  ),
                ).then((_) => _loadPendingCreationCount());
              },
            ),
          ),
          const SizedBox(height: 16),
        ],
        Container(
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.02),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Column(
            children: [
              _buildSettingsTile('계정 설정', Symbols.settings, textColor, secondaryTextColor, borderColor, onTap: () {
                Navigator.push(context, MaterialPageRoute(builder: (_) => const AccountSettingsPage())).then((_) => _fetchProfile());
              }),
              _buildSettingsTile('도움말', Symbols.help, textColor, secondaryTextColor, borderColor, onTap: () {
                Navigator.push(context, MaterialPageRoute(builder: (_) => const HelpPage()));
              }),
              // 업무 #42: 앱 안에서 개인정보처리방침 상시 열람 경로 (Play 사용자 데이터 정책)
              _buildSettingsTile('개인정보처리방침', Symbols.policy, textColor, secondaryTextColor, borderColor, isLast: true, onTap: () {
                Navigator.push(context, MaterialPageRoute(builder: (_) => const PrivacyPolicyPage()));
              }),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: TextButton.icon(
            onPressed: _logout,
            style: TextButton.styleFrom(
              backgroundColor: surfaceColor,
              foregroundColor: Colors.red[500],
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: borderColor),
              ),
              elevation: 0,
            ),
            icon: const Icon(Symbols.logout),
            label: const Text(
              '로그아웃',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSettingsTile(
      String title, IconData icon, Color textColor, Color secondaryTextColor, Color borderColor,
      {bool isLast = false, VoidCallback? onTap, int badgeCount = 0}) {
    return Container(
      decoration: BoxDecoration(
        border: isLast ? null : Border(bottom: BorderSide(color: borderColor.withValues(alpha: 0.5))),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: Icon(icon, color: secondaryTextColor),
        title: Text(
          title,
          style: TextStyle(
            color: textColor,
            fontWeight: FontWeight.w500,
          ),
        ),
        trailing: badgeCount > 0
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '대기 $badgeCount건',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Symbols.chevron_right, color: Colors.grey[400]),
                ],
              )
            : Icon(Symbols.chevron_right, color: Colors.grey[400]),
        onTap: onTap ?? () {},
      ),
    );
  }
}
