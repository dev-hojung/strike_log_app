/// 서버 오류 응답 본문에서 화면에 보여 줄 문구를 꺼낸다 (#172).
///
/// - `{message: "..."}` → 앞뒤 공백을 지운 값 (비면 null)
/// - `{message: ["a", "b"]}` (NestJS ValidationPipe 형식) → 문자열 항목만 정리해 줄바꿈으로 이음
/// - Map이 아니거나 message가 없거나 다른 타입 → null
///
/// Dio 내부 영어 문구(`DioException.message`)는 여기서 다루지 않는다. 화면은 null이면 기본 문구를 쓴다.
String? extractServerMessage(dynamic data) {
  if (data is! Map) return null;
  final raw = data['message'];
  if (raw is String) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
  if (raw is List) {
    final parts = raw
        .whereType<String>()
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    return parts.isEmpty ? null : parts.join('\n');
  }
  return null;
}
