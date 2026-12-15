import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/legal_urls.dart';

/// URL을 외부 브라우저로 연다. 열지 못하면 false.
typedef PrivacyUrlLauncher = Future<bool> Function(Uri uri);

Future<bool> _openExternal(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// 개인정보처리방침 (#132).
///
/// 방침 전문과 시행일은 기준 문서(`LegalUrls.privacyPolicy`) 한 곳에만 있다.
/// 이 화면은 짧은 요약과 "전체 방침 보기"(외부 브라우저)만 보여준다.
/// 요약에는 날짜나 기준 문서에 없는 새 사실을 넣지 않는다.
/// 오프라인이어도 화면과 요약은 열린다. 브라우저를 열 수 없으면 URL과 복사 버튼을 보여준다.
class PrivacyPolicyPage extends StatefulWidget {
  const PrivacyPolicyPage({super.key, this.launcher, this.languageCode});

  /// 테스트용 주입. null이면 url_launcher로 외부 브라우저를 연다.
  final PrivacyUrlLauncher? launcher;

  /// 테스트용 주입. null이면 기기 언어를 쓴다.
  final String? languageCode;

  @override
  State<PrivacyPolicyPage> createState() => _PrivacyPolicyPageState();
}

class _PrivacyPolicyPageState extends State<PrivacyPolicyPage> {
  static const _summary = [
    '계정: 이메일, 닉네임, 선택 프로필 이미지',
    '볼링 기록·클럽 활동',
    '광고(Google AdMob, 광고 SDK 진단 정보 포함), 이용 통계(Google Analytics for Firebase)',
    '회원 탈퇴: 프로필 > 계정 설정 > 회원 탈퇴',
  ];

  bool _launchFailed = false;

  Uri get _uri {
    final lang = widget.languageCode ??
        WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return LegalUrls.privacyPolicyFor(lang);
  }

  Future<void> _open() async {
    var ok = false;
    try {
      ok = await (widget.launcher ?? _openExternal)(_uri);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() => _launchFailed = !ok);
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _uri.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('주소를 복사했습니다.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.backgroundDark : AppColors.backgroundLight;
    final textPrimary = isDark ? Colors.white : AppColors.textPrimaryLight;
    final textSecondary =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(Symbols.arrow_back, color: textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          '개인정보처리방침',
          style: TextStyle(
            color: textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
          child: DefaultTextStyle(
            style: TextStyle(color: textPrimary, fontSize: 14, height: 1.6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Strike Log는 서비스 제공에 필요한 최소한의 정보만 다룹니다.'),
                const SizedBox(height: 16),
                for (final item in _summary) _bullet(item, textSecondary),
                const SizedBox(height: 16),
                const Text('전체 내용은 웹 문서에서 확인하세요.'),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const Key('privacyOpenFull'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _open,
                    icon: const Icon(Symbols.open_in_new, size: 18),
                    label: const Text('전체 방침 보기'),
                  ),
                ),
                if (_launchFailed) ...[
                  const SizedBox(height: 20),
                  Text(
                    '브라우저를 열 수 없습니다. 아래 주소를 복사해 브라우저에서 열어 주세요.',
                    style: TextStyle(color: textSecondary, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    _uri.toString(),
                    key: const Key('privacyUrlText'),
                    style: TextStyle(color: textPrimary, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('privacyCopyUrl'),
                    onPressed: _copy,
                    icon: const Icon(Symbols.content_copy, size: 18),
                    label: const Text('주소 복사'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bullet(String text, Color dotColor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 8, right: 8),
            child: Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
            ),
          ),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
