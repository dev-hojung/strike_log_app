import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/services/pending_join_requests_service.dart';
import '../../../../core/widgets/avatar_image.dart';
import '../../data/services/club_join_requests_service.dart';
import '../widgets/approval_failure_snack_bar.dart';

/// 클럽장이 가입 신청을 승인/거절하는 페이지.
class ClubJoinRequestsPage extends StatefulWidget {
  final int clubId;
  final String clubName;

  const ClubJoinRequestsPage({
    super.key,
    required this.clubId,
    required this.clubName,
  });

  @override
  State<ClubJoinRequestsPage> createState() => _ClubJoinRequestsPageState();
}

class _ClubJoinRequestsPageState extends State<ClubJoinRequestsPage> {
  final ClubJoinRequestsService _service = ClubJoinRequestsService();

  List<Map<String, dynamic>> _requests = [];
  bool _isLoading = true;
  final Set<String> _processing = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await _service.fetchPending(widget.clubId);
    if (!mounted) return;
    setState(() {
      _requests = list;
      _isLoading = false;
    });
  }

  Future<void> _handle(String requestId, bool approve) async {
    if (approve) return _approve(requestId);
    return _reject(requestId);
  }

  bool _isListed(String requestId) =>
      _requests.any((r) => r['id'].toString() == requestId);

  /// 승인 (#172): 실패하면 서버 사유를 보여 주고, 409면 "거절하기"로 바로 정리할 수 있게 한다.
  Future<void> _approve(String requestId) async {
    setState(() => _processing.add(requestId));
    final result = await _service.approve(widget.clubId, requestId);
    if (!mounted) return;
    setState(() {
      _processing.remove(requestId);
      if (result.ok) {
        _requests.removeWhere((r) => r['id'].toString() == requestId);
      }
    });
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    if (result.ok) {
      // 네비/헤더의 가입 신청 뱃지 카운트도 즉시 감소.
      PendingJoinRequestsService.instance.decrement();
      messenger.showSnackBar(const SnackBar(content: Text('가입을 승인했습니다.')));
      return;
    }
    // 실패: 카드는 목록에 남긴다 (신청은 PENDING 유지).
    messenger.showSnackBar(
      approvalFailureSnackBar(
        message: result.message ?? '처리에 실패했습니다. 다시 시도해주세요.',
        actionLabel: result.isMembershipConflict ? '거절하기' : null,
        onAction: () {
          if (!mounted) return;
          // 이미 처리 중이거나 목록에서 사라졌으면 중복 요청을 보내지 않는다.
          if (_processing.contains(requestId) || !_isListed(requestId)) return;
          _reject(requestId);
        },
      ),
    );
  }

  /// 거절: 기존 동작·문구 그대로.
  Future<void> _reject(String requestId) async {
    setState(() => _processing.add(requestId));
    final ok = await _service.reject(widget.clubId, requestId);
    if (!mounted) return;
    setState(() {
      _processing.remove(requestId);
      if (ok) {
        _requests.removeWhere((r) => r['id'].toString() == requestId);
      }
    });
    if (ok) {
      // 네비/헤더의 가입 신청 뱃지 카운트도 즉시 감소.
      PendingJoinRequestsService.instance.decrement();
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok ? '가입 신청을 거절했습니다.' : '처리에 실패했습니다. 다시 시도해주세요.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor:
          isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Symbols.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          '가입 신청 관리',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : AppColors.textPrimaryLight,
          ),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        top: false,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _requests.isEmpty
                ? _buildEmpty(isDark)
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _requests.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (_, i) => _buildCard(_requests[i], isDark),
                    ),
                  ),
      ),
    );
  }

  Widget _buildEmpty(bool isDark) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 120),
      children: [
        Icon(
          Symbols.inbox,
          size: 56,
          color: isDark
              ? AppColors.textSecondaryDark
              : AppColors.textSecondaryLight,
        ),
        const SizedBox(height: 16),
        Text(
          '대기 중인 가입 신청이 없어요',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : AppColors.textPrimaryLight,
          ),
        ),
      ],
    );
  }

  Widget _buildCard(Map<String, dynamic> req, bool isDark) {
    final id = req['id'].toString();
    final nickname = (req['nickname'] ?? '익명') as String;
    final message = (req['message'] ?? '') as String;
    final imageUrl = req['profileImageUrl'] as String?;
    final busy = _processing.contains(id);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.surfaceDark : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isDark ? Colors.white10 : Colors.black12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: Colors.white10,
                  shape: BoxShape.circle,
                ),
                clipBehavior: Clip.antiAlias,
                alignment: Alignment.center,
                child: AvatarImage(
                  url: imageUrl,
                  fallback: Text(
                    nickname.isNotEmpty ? nickname[0] : '?',
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  nickname,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : AppColors.textPrimaryLight,
                  ),
                ),
              ),
            ],
          ),
          if (message.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.04)
                    : Colors.black.withValues(alpha: 0.03),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: isDark
                      ? AppColors.textSecondaryDark
                      : AppColors.textSecondaryLight,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: busy ? null : () => _handle(id, false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                    side: const BorderSide(color: Colors.redAccent),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('거절',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: busy ? null : () => _handle(id, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2),
                        )
                      : const Text('승인',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
