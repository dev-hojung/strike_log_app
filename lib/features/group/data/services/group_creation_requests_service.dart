import 'package:dio/dio.dart';

import '../../../../core/services/api_client.dart';
import '../models/approval_result.dart';
import 'server_message.dart';

/// 클럽 생성이 정책으로 막혔을 때(409 Conflict). 서버 문구를 그대로 보여 준다.
/// 사유: 1인 1클럽, 이름 중복, 승인제 시절 남은 심사 중 신청, 24시간 생성 횟수 초과 (#206).
class CreationRequestConflictException implements Exception {
  final String message;
  const CreationRequestConflictException(this.message);
  @override
  String toString() => message;
}

/// 그 외 사유로 클럽 생성에 실패했을 때.
class CreationRequestFailedException implements Exception {
  final String message;
  const CreationRequestFailedException(this.message);
  @override
  String toString() => message;
}

/// 신청 목록 조회 실패 (#168). 화면에서 "0건"과 "불러오지 못함"을 구분하는 데 쓴다.
class CreationRequestsLoadException implements Exception {
  final int? statusCode;
  final String message;
  final String context;
  const CreationRequestsLoadException({
    this.statusCode,
    required this.message,
    required this.context,
  });

  /// 401(세션 만료)은 ApiClient가 로그아웃으로 처리하므로 오류 리포트에서 뺀다.
  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() =>
      'CreationRequestsLoadException($context, status=$statusCode): $message';
}

/// 클럽 생성(+ 승인제 시절 남은 신청 관리) REST 래퍼.
///
/// #206: 승인제가 없어져 POST 시 서버가 즉시 클럽을 만든다(응답 status=approved,
/// approved_group_id). 엔드포인트 이름은 구버전 앱 호환을 위해 그대로다.
///
/// 백엔드 엔드포인트 (JWT 인증 기준 — 서버가 토큰의 user.id로 식별):
/// - POST   /groups/creation-requests              클럽 즉시 생성
/// - GET    /groups/creation-requests/me           내 신청 목록
/// - GET    /groups/creation-requests?status=...   [ADMIN] 전체 신청
/// - POST   /groups/creation-requests/:id/approve  [ADMIN]
/// - POST   /groups/creation-requests/:id/reject   [ADMIN]
/// - POST   /groups/creation-requests/:id/cancel   본인 취소
class GroupCreationRequestsService {
  /// 테스트에서 가짜 응답을 주입할 때만 넘긴다. 기본은 앱 공용 [ApiClient] (#168).
  GroupCreationRequestsService({Dio? dio}) : _injectedDio = dio;

  final Dio? _injectedDio;
  Dio get _dio => _injectedDio ?? ApiClient().dio;

  /// 클럽 생성 (#206: 즉시 생성).
  /// - 성공: 저장된 생성 기록 row(Map, status=approved·approved_group_id) 반환
  /// - 정책 위반(409): [CreationRequestConflictException] (서버 문구)
  /// - 그 외 모든 실패: [CreationRequestFailedException] (사유 포함)
  Future<Map<String, dynamic>> createRequest({
    required String name,
    String? description,
    String? activityRegion,
    String? coverImageUrl,
  }) async {
    try {
      final res = await _dio.post(
        '/groups/creation-requests',
        data: {
          'name': name,
          if (description != null && description.isNotEmpty) 'description': description,
          if (activityRegion != null && activityRegion.isNotEmpty)
            'activity_region': activityRegion,
          if (coverImageUrl != null && coverImageUrl.isNotEmpty)
            'cover_image_url': coverImageUrl,
        },
      );
      if (res.data is Map) {
        return Map<String, dynamic>.from(res.data);
      }
      throw const CreationRequestFailedException(
          '서버 응답 형식이 예상과 다릅니다.');
    } on DioException catch (e) {
      if (e.response?.statusCode == 409) {
        final msg = _extractMessage(e.response?.data) ?? '지금은 클럽을 만들 수 없어요.';
        throw CreationRequestConflictException(msg);
      }
      final msg = _extractMessage(e.response?.data) ?? e.message ?? '네트워크 오류';
      throw CreationRequestFailedException(msg);
    }
  }

  /// 문자열·배열 message 모두 처리하는 공용 규칙 (#172).
  String? _extractMessage(dynamic data) => extractServerMessage(data);

  /// 내 신청 목록 (모든 상태, 최신순).
  /// 실패하면 빈 목록 대신 [CreationRequestsLoadException]을 던진다 (#168).
  /// 예전에는 실패를 `[]`로 삼켜 "신청이 없음"과 "조회 실패"가 구분되지 않았다.
  Future<List<Map<String, dynamic>>> listMyRequests() async {
    return _getList('/groups/creation-requests/me', context: 'listMyRequests');
  }

  /// [ADMIN] 상태별 신청 목록.
  /// 실패(401/403/500/네트워크/응답 형식 오류)는 [CreationRequestsLoadException]으로 알린다 (#168).
  Future<List<Map<String, dynamic>>> listForAdmin({String? status}) async {
    return _getList(
      '/groups/creation-requests',
      queryParameters: {if (status != null) 'status': status},
      context: 'listForAdmin(status=$status)',
    );
  }

  Future<List<Map<String, dynamic>>> _getList(
    String path, {
    Map<String, dynamic>? queryParameters,
    required String context,
  }) async {
    final Response res;
    try {
      res = await _dio.get(path, queryParameters: queryParameters);
    } on DioException catch (e) {
      throw CreationRequestsLoadException(
        statusCode: e.response?.statusCode,
        message: _extractMessage(e.response?.data) ?? e.message ?? '네트워크 오류',
        context: context,
      );
    }
    final data = res.data;
    if (data is List) {
      return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    throw CreationRequestsLoadException(
      statusCode: res.statusCode,
      message: '응답 형식 오류: ${data.runtimeType}',
      context: context,
    );
  }

  /// [ADMIN] 신청 승인.
  /// 실패하면 서버 상태 코드와 문구를 담아 돌려준다 (#172).
  /// 신청자가 이미 다른 클럽 소속이면 409 — [ApprovalResult.isMembershipConflict].
  Future<ApprovalResult> approve({required int requestId}) async {
    try {
      await _dio.post(
        '/groups/creation-requests/$requestId/approve',
      );
      return const ApprovalResult.success();
    } on DioException catch (e) {
      return ApprovalResult.fromDioException(e);
    } catch (_) {
      return const ApprovalResult.unknownFailure();
    }
  }

  Future<bool> reject({
    required int requestId,
    required String reason,
  }) async {
    try {
      await _dio.post(
        '/groups/creation-requests/$requestId/reject',
        data: {'reason': reason},
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> cancel({required int requestId}) async {
    try {
      await _dio.post(
        '/groups/creation-requests/$requestId/cancel',
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
