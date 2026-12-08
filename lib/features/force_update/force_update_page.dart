import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/store_urls.dart';
import '../../core/services/analytics/analytics_service.dart';
import 'force_update_strings.dart';

/// URL을 외부 앱으로 연다. 열지 못하면 false.
typedef StoreUrlLauncher = Future<bool> Function(Uri uri);

Future<bool> _openExternal(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// 강제 업데이트 화면 S1 (#174, 디자인 02_design.md 3-1).
///
/// 닫기·뒤로 가기·광고가 없다. 업데이트 버튼은 Android에서 Play 스토어(market:// → 웹 폴백),
/// iOS에서 App Store(`StoreUrls.appStore`)를 연다.
class ForceUpdatePage extends StatefulWidget {
  const ForceUpdatePage({
    super.key,
    this.version,
    this.currentBuild,
    this.minBuild,
    this.launcher,
    this.languageCode,
    this.isIOS,
    this.appStoreUrl = StoreUrls.appStore,
  });

  final String? version;
  final int? currentBuild;
  final int? minBuild;

  /// 테스트용 주입. null이면 url_launcher.
  final StoreUrlLauncher? launcher;

  /// 테스트용 주입. null이면 기기 언어.
  final String? languageCode;

  /// 테스트용 주입. null이면 실제 플랫폼.
  final bool? isIOS;

  /// iOS에서 열 App Store URL. 기본값은 [StoreUrls.appStore]. 비면 열기 시도 없이 스낵바.
  /// 테스트에서 빈 값·URL 있음 분기를 모두 확인하려고 주입한다 (#203).
  final String appStoreUrl;

  /// 현재 떠 있는지 (복귀 시 중복 push 방지).
  static bool isActive = false;

  @override
  State<ForceUpdatePage> createState() => _ForceUpdatePageState();
}

class _ForceUpdatePageState extends State<ForceUpdatePage> {
  bool _launching = false;

  @override
  void initState() {
    super.initState();
    ForceUpdatePage.isActive = true;
    final params = <String, Object>{
      if (widget.currentBuild != null)
        AnalyticsParams.currentBuild: '${widget.currentBuild}',
      if (widget.minBuild != null)
        AnalyticsParams.minBuild: '${widget.minBuild}',
    };
    AnalyticsService.instance
        .logEvent(AnalyticsEvents.forceUpdateShown, params);
  }

  @override
  void dispose() {
    ForceUpdatePage.isActive = false;
    super.dispose();
  }

  String get _languageCode =>
      widget.languageCode ??
      WidgetsBinding.instance.platformDispatcher.locale.languageCode;

  bool get _isIOS => widget.isIOS ?? (!kIsWeb && Platform.isIOS);

  Future<void> _onUpdate(ForceUpdateStrings s) async {
    if (_launching) return;
    setState(() => _launching = true);
    AnalyticsService.instance.logEvent(AnalyticsEvents.forceUpdateStoreTap);
    final launch = widget.launcher ?? _openExternal;
    final candidates = _isIOS
        ? [
            if (widget.appStoreUrl.isNotEmpty) Uri.parse(widget.appStoreUrl),
          ]
        : [StoreUrls.playMarket, StoreUrls.playWeb];
    var opened = false;
    for (final uri in candidates) {
      if (await launch(uri)) {
        opened = true;
        break;
      }
    }
    if (!mounted) return;
    setState(() => _launching = false);
    if (!opened) _showStoreError(s);
  }

  void _showStoreError(ForceUpdateStrings s) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        key: const Key('forceUpdateStoreError'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        backgroundColor:
            dark ? AppColors.surfaceDark : AppColors.textPrimaryLight,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: dark
              ? const BorderSide(color: Color(0xFF334155))
              : BorderSide.none,
        ),
        content: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Symbols.error_outline,
                size: 20,
                color: dark ? const Color(0xFFF87171) : const Color(0xFFDC2626)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                s.storeError,
                style: const TextStyle(
                    fontSize: 14, height: 1.45, color: Colors.white),
              ),
            ),
          ],
        ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final s = ForceUpdateStrings.of(_languageCode);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? AppColors.backgroundDark : AppColors.backgroundLight;
    final textPrimary =
        dark ? AppColors.textPrimaryDark : AppColors.textPrimaryLight;
    final textSecondary =
        dark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final accent = dark ? const Color(0xFF3B82F6) : const Color(0xFF2563EB);

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: bg,
        body: SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      const Spacer(flex: 3),
                      const SizedBox(height: 24),
                      _Badge(bg: bg, accent: accent),
                      const SizedBox(height: 12),
                      Text(
                        'STRIKE LOG',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                          letterSpacing: 1.5,
                          color: textSecondary,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        s.title,
                        key: const Key('forceUpdateTitle'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          height: 1.3,
                          letterSpacing: -0.4,
                          color: textPrimary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: Text(
                          s.body,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.55,
                            letterSpacing: -0.1,
                            color: textSecondary,
                          ),
                        ),
                      ),
                      const Spacer(flex: 4),
                      const SizedBox(height: 32),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          key: const Key('forceUpdateButton'),
                          onPressed: _launching ? null : () => _onUpdate(s),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(double.infinity, 56),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 14),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor:
                                AppColors.primary.withValues(alpha: 0.6),
                            disabledForegroundColor: Colors.white,
                            elevation: 2,
                            shadowColor:
                                AppColors.primary.withValues(alpha: 0.25),
                          ),
                          child: _launching
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white),
                                )
                              : Text(
                                  s.button,
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      height: 1.25),
                                ),
                        ),
                      ),
                      if (widget.version != null &&
                          widget.currentBuild != null) ...[
                        const SizedBox(height: 16),
                        Text(
                          s.currentVersion(
                              widget.version!, widget.currentBuild!),
                          key: const Key('forceUpdateCurrentVersion'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            height: 1.3,
                            color: textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 브랜드 배지(80×80) + 우하단 업데이트 칩(28×28).
class _Badge extends StatelessWidget {
  const _Badge({required this.bg, required this.accent});
  final Color bg;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 88,
      height: 88,
      child: Stack(
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: AppColors.primary,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.28),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: const Icon(Symbols.sports_score,
                size: 42, color: Colors.white, fill: 1.0),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
                border: Border.all(color: bg, width: 3),
              ),
              child: const Icon(Symbols.arrow_upward,
                  size: 16, weight: 700, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}
