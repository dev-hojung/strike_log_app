import 'package:flutter/foundation.dart';

/// 로컬 로그 래퍼 (debug 전용, 외부 전송 없음).
///
/// - 디버그: 콘솔(debugPrint)로 출력
/// - 릴리즈: 아무것도 출력·전송하지 않는다 (logcat 유출 방지)
///
/// 외부 오류 수집 SDK는 쓰지 않는다 (#349, 2026-12-11 결정).
/// 호출부 호환을 위해 시그니처(`Future<void>`, `extra` 포함)는 유지한다.
class AppLogger {
  AppLogger._();

  /// 일반 에러 보고. non-fatal.
  static Future<void> captureError(
    Object error, {
    StackTrace? stackTrace,
    String? context,
    Map<String, dynamic>? extra,
  }) async {
    // 콘솔 출력 (개발 모드 전용 — release logcat 유출 방지)
    if (kDebugMode) {
      debugPrint('[AppLogger] ${context ?? ''} $error');
      if (stackTrace != null) {
        debugPrintStack(stackTrace: stackTrace, label: context);
      }
      if (extra != null && extra.isNotEmpty) {
        debugPrint('[AppLogger] extra: $extra');
      }
    }
  }

  /// 단순 정보 메시지.
  static void info(String message) {
    // release logcat에 내부 정보(소켓 ID·이벤트 등)가 남지 않도록 debug 전용.
    if (kDebugMode) debugPrint('[AppLogger][info] $message');
  }
}
