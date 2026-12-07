import 'package:flutter/material.dart';

/// 버튼이 있는 실패 SnackBar의 표시 시간 (#172). Flutter 버전별 기본값 차이를 피하려고 고정한다.
const approvalFailureActionDuration = Duration(seconds: 6);

/// 승인 실패 SnackBar (#172).
///
/// - 서버 문구가 길어도 화면이 깨지지 않게 최대 4줄로 자른다.
/// - [actionLabel]이 있으면(409) 반려/거절 버튼을 붙이고 6초 동안 보여 준다.
SnackBar approvalFailureSnackBar({
  required String message,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final hasAction = actionLabel != null && onAction != null;
  final text = Text(
    message,
    maxLines: 4,
    overflow: TextOverflow.ellipsis,
  );
  if (!hasAction) return SnackBar(content: text);
  return SnackBar(
    content: text,
    duration: approvalFailureActionDuration,
    action: SnackBarAction(label: actionLabel, onPressed: onAction),
  );
}
