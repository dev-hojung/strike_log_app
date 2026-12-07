import 'package:dio/dio.dart';

import '../../../../core/services/api_client.dart';
import '../models/approval_result.dart';

/// 클럽장이 가입 신청을 관리하기 위한 REST 래퍼.
///
/// 기대 엔드포인트:
/// - `GET    /groups/:clubId/join-requests`                  → `List<JoinRequest>`
/// - `POST   /groups/:clubId/join-requests/:requestId/approve`
/// - `POST   /groups/:clubId/join-requests/:requestId/reject`
///
/// JoinRequest 스키마 예시:
/// ```json
/// {
///   "id": "uuid",
///   "userId": "...",
///   "nickname": "...",
///   "profileImageUrl": "...",
///   "message": "...",
///   "createdAt": "ISO8601"
/// }
/// ```
class ClubJoinRequestsService {
  /// 테스트에서 가짜 응답을 주입할 때만 넘긴다. 기본은 앱 공용 [ApiClient] (#172, #168과 같은 방식).
  ClubJoinRequestsService({Dio? dio}) : _injectedDio = dio;

  final Dio? _injectedDio;
  Dio get _dio => _injectedDio ?? ApiClient().dio;

  Future<List<Map<String, dynamic>>> fetchPending(int clubId) async {
    try {
      final res = await _dio.get('/groups/$clubId/join-requests');
      final data = res.data;
      if (data is List) {
        return data.map((e) => Map<String, dynamic>.from(e)).toList();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  /// 가입 신청 승인.
  /// 실패하면 서버 상태 코드와 문구를 담아 돌려준다 (#172).
  /// 신청자가 이미 다른 클럽 소속이면 409 — [ApprovalResult.isMembershipConflict].
  Future<ApprovalResult> approve(int clubId, String requestId) async {
    try {
      await _dio.post('/groups/$clubId/join-requests/$requestId/approve');
      return const ApprovalResult.success();
    } on DioException catch (e) {
      return ApprovalResult.fromDioException(e);
    } catch (_) {
      return const ApprovalResult.unknownFailure();
    }
  }

  Future<bool> reject(int clubId, String requestId) async {
    try {
      await _dio.post('/groups/$clubId/join-requests/$requestId/reject');
      return true;
    } catch (_) {
      return false;
    }
  }
}
