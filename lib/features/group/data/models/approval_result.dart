import 'package:dio/dio.dart';

import '../services/server_message.dart';

/// 승인 요청 결과 (#172).
///
/// 예전 `approve()`는 `bool`만 돌려줘서 서버가 보낸 거부 사유(409 등)가 화면에 전달되지 않았다.
class ApprovalResult {
  final bool ok;

  /// 응답이 없으면(네트워크 오류 등) null.
  final int? statusCode;

  /// 서버 문구를 정리한 값. 없으면 null — 화면은 기본 문구를 쓴다.
  final String? message;

  const ApprovalResult({required this.ok, this.statusCode, this.message});

  const ApprovalResult.success() : this(ok: true);

  /// 응답이 없거나 예상하지 못한 예외.
  const ApprovalResult.unknownFailure() : this(ok: false);

  factory ApprovalResult.fromDioException(DioException e) => ApprovalResult(
        ok: false,
        statusCode: e.response?.statusCode,
        message: extractServerMessage(e.response?.data),
      );

  /// 신청자가 이미 다른 클럽 소속이라 승인이 막힘 (#169 서버 409).
  bool get isMembershipConflict => statusCode == 409;

  @override
  String toString() =>
      'ApprovalResult(ok: $ok, statusCode: $statusCode, message: $message)';
}
