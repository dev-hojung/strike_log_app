import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/services/app_logger.dart';

/// 네트워크 실패로 저장되지 못한 게임 payload를 로컬에 보관하는 저장소.
///
/// 각 드래프트는 고유 [id]와 원본 [payload], 저장 실패 시점 [failedAt]을 가진다.
/// 앱 재시작이나 홈 진입 시 자동으로 재시도하기 위한 소스.
class GameDraftRepository {
  static const _key = 'pending_game_drafts';

  Future<List<GameDraft>> getAllDrafts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      // 항목 단위 방어: 한 건이 손상돼도 나머지 정상 드래프트는 살린다.
      // (전체를 corrupt 처리하면 저장 대기 중인 다른 경기까지 유실된다)
      final drafts = <GameDraft>[];
      for (final e in list.whereType<Map<String, dynamic>>()) {
        try {
          drafts.add(GameDraft.fromJson(e));
        } catch (e, st) {
          AppLogger.captureError(
            e,
            stackTrace: st,
            context: 'gameDraftRepository.parseItemSkipped',
          );
        }
      }
      return drafts;
    } catch (e, st) {
      // JSON 손상 시: 덮어쓰기 대신 백업 키로 옮겨 원본 보존.
      // 이후 사용자/개발자가 직접 복구할 수 있도록.
      final backupKey =
          '${_key}__corrupt_${DateTime.now().millisecondsSinceEpoch}';
      await prefs.setString(backupKey, raw);
      await prefs.remove(_key);
      AppLogger.captureError(
        e,
        stackTrace: st,
        context: 'gameDraftRepository.parseCorrupt',
        extra: {'backupKey': backupKey, 'rawLength': raw.length},
      );
      return [];
    }
  }

  /// 새 드래프트 추가. id는 밀리초 epoch + random으로 고유 생성.
  Future<GameDraft> addDraft(Map<String, dynamic> payload) async {
    final drafts = await getAllDrafts();
    final draft = GameDraft(
      // 동일 마이크로초 내 동시 생성 충돌 방지: 길이 + payload 해시 접미.
      id: '${DateTime.now().microsecondsSinceEpoch}_${drafts.length}_${payload.hashCode}',
      payload: payload,
      failedAt: DateTime.now(),
    );
    drafts.add(draft);
    await _persist(drafts);
    return draft;
  }

  Future<void> removeDraft(String id) async {
    final drafts = await getAllDrafts();
    drafts.removeWhere((d) => d.id == id);
    await _persist(drafts);
  }

  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  Future<void> _persist(List<GameDraft> drafts) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(drafts.map((d) => d.toJson()).toList());
    await prefs.setString(_key, encoded);
  }
}

class GameDraft {
  final String id;
  final Map<String, dynamic> payload;
  final DateTime failedAt;

  const GameDraft({
    required this.id,
    required this.payload,
    required this.failedAt,
  });

  factory GameDraft.fromJson(Map<String, dynamic> json) => GameDraft(
        id: json['id']?.toString() ?? '',
        payload: json['payload'] is Map
            ? Map<String, dynamic>.from(json['payload'] as Map)
            : <String, dynamic>{},
        failedAt: DateTime.tryParse(json['failedAt']?.toString() ?? '') ??
            DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'payload': payload,
        'failedAt': failedAt.toIso8601String(),
      };
}
