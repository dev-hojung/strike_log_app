import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/services/app_logger.dart';
import '../../data/services/group_creation_requests_service.dart';
import '../widgets/approval_failure_snack_bar.dart';

/// 플랫폼 관리자 전용: 클럽 생성 신청 관리 페이지.
class AdminCreationRequestsPage extends StatefulWidget {
  const AdminCreationRequestsPage({super.key});

  @override
  State<AdminCreationRequestsPage> createState() =>
      _AdminCreationRequestsPageState();
}

class _AdminCreationRequestsPageState extends State<AdminCreationRequestsPage>
    with SingleTickerProviderStateMixin {
  final _service = GroupCreationRequestsService();
  late TabController _tabController;

  List<Map<String, dynamic>> _pending = [];
  List<Map<String, dynamic>> _approved = [];
  List<Map<String, dynamic>> _rejected = [];

  /// 탭별 조회 실패 (#168). null이면 정상 응답(0건 포함), 값이 있으면 실패.
  /// 예전에는 실패도 빈 목록으로 보여 "내역이 없습니다"와 구분되지 않았다.
  CreationRequestsLoadException? _pendingError;
  CreationRequestsLoadException? _approvedError;
  CreationRequestsLoadException? _rejectedError;

  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _fetchAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _fetchAll() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    // 서버는 JWT의 user.id로 관리자 여부를 판단. 클라이언트는 토큰 보유만 확인.
    final prefs = await SharedPreferences.getInstance();
    final uid = prefs.getString('user_id');
    if (uid == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    final results = await Future.wait([
      _load('pending'),
      _load('approved'),
      _load('rejected'),
    ]);
    if (!mounted) return;
    setState(() {
      _pending = results[0].items;
      _pendingError = results[0].error;
      _approved = results[1].items;
      _approvedError = results[1].error;
      _rejected = results[2].items;
      _rejectedError = results[2].error;
      _isLoading = false;
    });
  }

  /// 한 탭을 불러온다. 실패해도 다른 탭은 그대로 보이도록 예외를 결과로 바꾼다.
  Future<_TabResult> _load(String status) async {
    try {
      return _TabResult(await _service.listForAdmin(status: status), null);
    } on CreationRequestsLoadException catch (e, st) {
      if (!e.isUnauthorized) {
        AppLogger.captureError(e,
            stackTrace: st, context: 'admin_creation_requests.$status');
      }
      return _TabResult(const [], e);
    }
  }

  String _tabLabel(String name, List items, Object? error) =>
      '$name (${error != null ? '–' : items.length})';

  Future<void> _approve(Map<String, dynamic> req) async {
    final id = _idOf(req);
    if (id == 0) return;
    final confirmed = await _confirm('신청 승인', '"${req['name']}" 클럽을 생성합니다.');
    if (confirmed != true) return;
    final result = await _service.approve(requestId: id);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    // 같은 신청을 여러 번 눌러도 SnackBar가 쌓이지 않게 (#172)
    messenger.hideCurrentSnackBar();
    if (result.ok) {
      messenger.showSnackBar(const SnackBar(content: Text('승인 완료')));
      _fetchAll();
      return;
    }
    // 실패: 서버 사유를 보여 주고, 카드는 대기 탭에 남긴다 (신청은 PENDING 유지).
    // 409(신청자가 이미 다른 클럽 소속)면 반려로 바로 이어지게 한다. 반려는 사유 시트를 반드시 거친다.
    messenger.showSnackBar(
      approvalFailureSnackBar(
        message: result.message ?? '승인 실패',
        actionLabel: result.isMembershipConflict ? '반려하기' : null,
        onAction: () {
          if (!mounted) return;
          _reject(req);
        },
      ),
    );
  }

  Future<void> _reject(Map<String, dynamic> req) async {
    final id = _idOf(req);
    if (id == 0) return;

    final reason = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => const _RejectReasonSheet(),
    );
    if (reason == null) return;

    final ok = await _service.reject(requestId: id, reason: reason);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ok ? '반려 완료' : '반려 실패')),
    );
    if (ok) _fetchAll();
  }

  Future<bool?> _confirm(String title, String body) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('진행'),
          ),
        ],
      ),
    );
  }

  int _idOf(Map<String, dynamic> req) {
    final v = req['id'];
    if (v is int) return v;
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor:
          isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text('클럽 생성 신청 관리'),
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: _tabLabel('대기', _pending, _pendingError)),
            Tab(text: _tabLabel('승인', _approved, _approvedError)),
            Tab(text: _tabLabel('반려', _rejected, _rejectedError)),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _pendingError != null
                    ? _buildError(_pendingError!, isDark)
                    : _buildList(_pending, isDark, interactive: true),
                _approvedError != null
                    ? _buildError(_approvedError!, isDark)
                    : _buildList(_approved, isDark),
                _rejectedError != null
                    ? _buildError(_rejectedError!, isDark)
                    : _buildList(_rejected, isDark),
              ],
            ),
    );
  }

  /// 조회 실패 화면 (#168): "내역이 없습니다"와 구분되게 오류 코드와 다시 시도를 보여 준다.
  Widget _buildError(CreationRequestsLoadException error, bool isDark) {
    final sub = isDark ? Colors.white54 : Colors.black54;
    final code = error.statusCode != null ? '오류 코드: ${error.statusCode}' : '네트워크 오류';
    return RefreshIndicator(
      onRefresh: _fetchAll,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: 400,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '목록을 불러오지 못했어요',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : AppColors.textPrimaryLight,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('($code)', style: TextStyle(color: sub, fontSize: 12)),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: _fetchAll,
                    child: const Text('다시 시도'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList(
    List<Map<String, dynamic>> items,
    bool isDark, {
    bool interactive = false,
  }) {
    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _fetchAll,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: 400,
              child: Center(
                child: Text(
                  '내역이 없습니다.',
                  style: TextStyle(
                    color: isDark ? Colors.white54 : Colors.black54,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _fetchAll,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (ctx, i) => _buildCard(items[i], isDark, interactive),
      ),
    );
  }

  Widget _buildCard(
    Map<String, dynamic> req,
    bool isDark,
    bool interactive,
  ) {
    final surface = isDark ? AppColors.surfaceDark : Colors.white;
    final text = isDark ? Colors.white : AppColors.textPrimaryLight;
    final sub =
        isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight;
    final status = req['status']?.toString() ?? '';
    final createdAt = DateTime.tryParse(req['created_at']?.toString() ?? '');
    final createdLabel = createdAt == null
        ? ''
        : '${createdAt.year}-${createdAt.month.toString().padLeft(2, '0')}-${createdAt.day.toString().padLeft(2, '0')}';
    final rejectReason = req['reject_reason']?.toString();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _buildStatusBadge(status),
              const Spacer(),
              if (createdLabel.isNotEmpty)
                Text(createdLabel,
                    style: TextStyle(color: sub, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 12),
          Text(req['name']?.toString() ?? '',
              style: TextStyle(
                  color: text, fontSize: 16, fontWeight: FontWeight.bold)),
          if ((req['description']?.toString() ?? '').isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              req['description'].toString(),
              style:
                  TextStyle(color: sub, fontSize: 13, height: 1.5),
            ),
          ],
          const SizedBox(height: 8),
          Text('신청자: ${_requesterLabel(req)}',
              style: TextStyle(color: sub, fontSize: 12)),
          if (rejectReason != null && rejectReason.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('반려 사유: ${_rejectReasonLabel(rejectReason)}',
                style: TextStyle(color: sub, fontSize: 12)),
          ],
          if (interactive) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _reject(req),
                    icon: const Icon(Symbols.close),
                    label: const Text('반려'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _approve(req),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Symbols.check),
                    label: const Text('승인'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusBadge(String status) {
    late Color color;
    late String label;
    switch (status) {
      case 'pending':
        color = AppColors.primary;
        label = '대기';
        break;
      case 'approved':
        color = Colors.green;
        label = '승인';
        break;
      case 'rejected':
        color = Colors.redAccent;
        label = '반려';
        break;
      case 'cancelled':
        color = Colors.grey;
        label = '취소';
        break;
      default:
        color = Colors.grey;
        label = status;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }

  /// 신청자 표시 라벨: "닉네임 (이메일)". requester가 없으면 UUID 일부만.
  String _requesterLabel(Map<String, dynamic> req) {
    final requester = req['requester'];
    if (requester is Map) {
      final nickname = requester['nickname']?.toString();
      final email = requester['email']?.toString();
      if (nickname != null && nickname.isNotEmpty) {
        return email != null && email.isNotEmpty
            ? '$nickname ($email)'
            : nickname;
      }
      if (email != null && email.isNotEmpty) return email;
    }
    final uid = req['requester_id']?.toString() ?? '';
    return uid.length > 12 ? '${uid.substring(0, 8)}…' : uid;
  }

  String _rejectReasonLabel(String key) {
    switch (key) {
      case 'inappropriate_name':
        return '부적절한 이름';
      case 'duplicate':
        return '유사 클럽 이미 존재';
      case 'incomplete_info':
        return '정보 불충분';
      case 'other':
        return '기타';
      default:
        return key;
    }
  }
}

class _RejectReasonSheet extends StatefulWidget {
  const _RejectReasonSheet();

  @override
  State<_RejectReasonSheet> createState() => _RejectReasonSheetState();
}

class _RejectReasonSheetState extends State<_RejectReasonSheet> {
  String _selected = 'inappropriate_name';

  static const _reasons = [
    ('inappropriate_name', '부적절한 이름'),
    ('duplicate', '유사 클럽 이미 존재'),
    ('incomplete_info', '정보 불충분'),
    ('other', '기타'),
  ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '반려 사유 선택',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
            ),
            RadioGroup<String>(
              groupValue: _selected,
              onChanged: (v) => setState(() => _selected = v!),
              child: Column(
                children: _reasons
                    .map((r) => RadioListTile<String>(
                          value: r.$1,
                          title: Text(r.$2),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                        ))
                    .toList(),
              ),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, _selected),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(48),
              ),
              child: const Text('반려하기'),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabResult {
  final List<Map<String, dynamic>> items;
  final CreationRequestsLoadException? error;
  const _TabResult(this.items, this.error);
}
