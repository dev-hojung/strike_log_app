import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../api_client.dart';
import 'analytics_service.dart';

/// 서버의 내 게임 수를 가져오는 함수. 실패하면 null.
typedef ServerGameCountFetcher = Future<int?> Function();

/// "첫 게임" / "7일 내 재기록" 판정 (업무 #42 PRD 4-3).
///
/// 원칙: **누락은 허용, 중복은 허용하지 않는다.**
/// - `is_first=true`는 로컬 기록이 없고, 서버 게임 수가 0으로 **확인된** 경우에만.
///   서버 확인이 실패하면 false로 보낸다(재설치한 기존 사용자를 첫 게임으로 잘못 세지 않기 위해).
/// - `repeat_record_7d`는 첫 게임 완료 시각이 이 기기에 남아 있을 때만, 평생 1번.
///
/// 로컬 저장 값(SharedPreferences, 기기 밖으로 나가지 않음):
/// - [kFirstGameStartedAt], [kFirstGameCompletedAt]: epoch ms
/// - [kRepeat7dDone]: 재기록 판정 종료(기록했거나 7일이 지남)
/// - [kHadPriorGames]: 이 계정에 이 기기 밖에서 만든 게임이 이미 있음
/// - [kOwner]: 위 값이 어느 계정 것인지 (다른 계정으로 로그인하면 초기화)
class FunnelTracker {
  FunnelTracker({
    Future<SharedPreferences> Function()? prefs,
    DateTime Function()? clock,
    AnalyticsService? analytics,
  })  : _prefs = prefs ?? SharedPreferences.getInstance,
        _clock = clock ?? DateTime.now,
        _analytics = analytics ?? AnalyticsService.instance;

  static FunnelTracker instance = FunnelTracker();

  final Future<SharedPreferences> Function() _prefs;
  final DateTime Function() _clock;
  final AnalyticsService _analytics;

  static const kFirstGameStartedAt = 'funnel_first_game_started_at';
  static const kFirstGameCompletedAt = 'funnel_first_game_completed_at';
  static const kRepeat7dDone = 'funnel_repeat_7d_done';
  static const kHadPriorGames = 'funnel_had_prior_games';
  static const kOwner = 'funnel_owner';

  /// 마지막으로 본 내 클럽 ID 목록 (기기 밖으로 나가지 않음, 이벤트에 넣지 않음).
  static const kKnownClubIds = 'funnel_known_club_ids';

  /// 가입 신청 경로 (`search` / `code`). 가입이 확정되면 `club_join`의 `via`로 쓰고 지운다.
  static const kPendingJoinVia = 'funnel_pending_join_via';

  static const Duration repeatWindow = Duration(hours: 168);

  /// 이번 실행에서 서버 게임 수 0이 확인됐는지.
  bool _serverZeroConfirmed = false;
  Future<void>? _checking;

  @visibleForTesting
  bool get serverZeroConfirmed => _serverZeroConfirmed;

  /// 로그인 성공 직후 호출. 다른 계정이면 이전 계정의 퍼널 상태를 지운다.
  Future<void> onLogin(String userId) async {
    final p = await _prefs();
    final owner = p.getString(kOwner);
    if (owner != userId) {
      await p.remove(kFirstGameStartedAt);
      await p.remove(kFirstGameCompletedAt);
      await p.remove(kRepeat7dDone);
      await p.remove(kHadPriorGames);
      await p.remove(kKnownClubIds);
      await p.remove(kPendingJoinVia);
      await p.setString(kOwner, userId);
      _serverZeroConfirmed = false;
      _checking = null;
    }
  }

  /// 첫 게임 후보인 사용자만 서버 게임 수를 확인한다(점수 입력 화면 진입 시).
  /// 이미 첫 게임을 끝냈거나 기존 게임이 있는 사용자는 API를 호출하지 않는다.
  Future<void> ensurePriorGamesChecked(ServerGameCountFetcher fetch) {
    return _checking ??= _check(fetch).whenComplete(() {
      // 실패했으면 다음 진입 때 다시 시도할 수 있게 한다.
      if (!_serverZeroConfirmed) _checking = null;
    });
  }

  Future<void> _check(ServerGameCountFetcher fetch) async {
    final p = await _prefs();
    if (p.containsKey(kFirstGameCompletedAt) ||
        (p.getBool(kHadPriorGames) ?? false)) {
      return;
    }
    final count = await fetch();
    if (count == null) return;
    if (count > 0) {
      await p.setBool(kHadPriorGames, true);
    } else {
      _serverZeroConfirmed = true;
    }
  }

  Future<bool> _isFirstCandidate(SharedPreferences p) async {
    final pending = _checking;
    if (pending != null) {
      await pending.timeout(const Duration(seconds: 5), onTimeout: () {});
    }
    if (p.getBool(kHadPriorGames) ?? false) return false;
    return _serverZeroConfirmed;
  }

  /// 게임의 첫 투구가 입력된 순간 1번 호출 (게임 1개당 1번은 호출부가 보장).
  Future<void> logGameStart({required String mode}) async {
    try {
      final p = await _prefs();
      var isFirst = false;
      if (!p.containsKey(kFirstGameStartedAt) &&
          !p.containsKey(kFirstGameCompletedAt) &&
          await _isFirstCandidate(p)) {
        await p.setInt(
            kFirstGameStartedAt, _clock().millisecondsSinceEpoch);
        isFirst = true;
      }
      await _analytics.logEvent(AnalyticsEvents.gameStart, {
        AnalyticsParams.mode: mode,
        AnalyticsParams.isFirst: isFirst ? 'true' : 'false',
      });
    } catch (e) {
      debugPrint('[Funnel] gameStart error: $e');
    }
  }

  /// 게임 저장이 **성공**한 직후 1번 호출. 드래프트 재전송·재시도 저장에서는 호출하지 않는다.
  Future<void> logGameComplete({
    required String mode,
    DateTime? startedAt,
  }) async {
    try {
      final p = await _prefs();
      final now = _clock();
      var isFirst = false;
      int? repeatDays;

      final completedMs = p.getInt(kFirstGameCompletedAt);
      if (completedMs == null) {
        if (await _isFirstCandidate(p)) {
          await p.setInt(kFirstGameCompletedAt, now.millisecondsSinceEpoch);
          isFirst = true;
        }
      } else if (!(p.getBool(kRepeat7dDone) ?? false)) {
        final elapsed = now
            .difference(DateTime.fromMillisecondsSinceEpoch(completedMs));
        if (elapsed.isNegative) {
          // 기기 시계 역행: 판단하지 않고 다음 기회로 넘긴다.
        } else if (elapsed <= repeatWindow) {
          repeatDays = elapsed.inDays.clamp(0, 7);
          await p.setBool(kRepeat7dDone, true);
        } else {
          await p.setBool(kRepeat7dDone, true); // 기간 지남 → 판정 종료
        }
      }

      await _analytics.logEvent(AnalyticsEvents.gameComplete, {
        AnalyticsParams.mode: mode,
        AnalyticsParams.isFirst: isFirst ? 'true' : 'false',
        if (startedAt != null)
          AnalyticsParams.inputDurationBucket:
              inputDurationBucket(now.difference(startedAt)),
      });
      if (repeatDays != null) {
        await _analytics.logEvent(AnalyticsEvents.repeatRecord7d, {
          AnalyticsParams.daysSinceFirst: repeatDays,
        });
      }
    } catch (e) {
      debugPrint('[Funnel] gameComplete error: $e');
    }
  }

  // ── 클럽 생성·가입 "확정" 판정 (QA #42 피드백) ─────────────────────────────
  //
  // 클럽 생성(관리자 승인)과 일반 가입(운영진 승인)은 승인 순간을 앱이 직접 알 수 없다.
  // 대신 `/groups/me` 응답(서버 기준 확정 멤버십)을 받을 때마다 마지막으로 본 클럽 ID와 비교해
  // 새로 생긴 클럽을 "확정"으로 본다.
  //   - 새 클럽의 leader_id == 나 → `club_create` (생성 확정)
  //   - 그 외                      → `club_join`   (가입 확정, via = 신청 경로 또는 other)
  // 첫 조회(기준선 없음)는 기준선만 저장하고 이벤트를 보내지 않는다 → 기존 클럽 중복 방지.
  // 신청 시점은 별도 이벤트 `club_create_request` / `club_join_request`로 남긴다.

  Future<void> _clubLock = Future.value();

  /// 가입 신청 성공 시 호출. 확정 시 `club_join`의 via로 쓴다.
  Future<void> markJoinRequested(String via) async {
    try {
      final p = await _prefs();
      await p.setString(kPendingJoinVia, via);
    } catch (e) {
      debugPrint('[Funnel] markJoinRequested error: $e');
    }
  }

  /// `/groups/me` 응답을 받을 때마다 호출. 동시에 여러 화면에서 불려도 순서대로 처리한다.
  Future<void> reconcileClubs(List<dynamic> groups, String userId) {
    final next = _clubLock.then((_) => _reconcileClubs(groups, userId));
    _clubLock = next.catchError((_) {});
    return next;
  }

  Future<void> _reconcileClubs(List<dynamic> groups, String userId) async {
    try {
      final current = <String, bool>{}; // clubId → 내가 클럽장인지
      for (final g in groups) {
        if (g is! Map) continue;
        final id = g['id']?.toString();
        if (id == null || id.isEmpty) continue;
        current[id] = g['leader_id']?.toString() == userId;
      }
      await _analytics.setHasClub(current.isNotEmpty);

      final p = await _prefs();
      final known = p.getStringList(kKnownClubIds);
      await p.setStringList(kKnownClubIds, current.keys.toList());
      if (known == null) return; // 기준선 저장만

      final added = current.keys.where((id) => !known.contains(id));
      for (final id in added) {
        if (current[id]!) {
          await _analytics.logEvent(AnalyticsEvents.clubCreate);
        } else {
          final via = p.getString(kPendingJoinVia) ?? 'other';
          await p.remove(kPendingJoinVia);
          await _analytics
              .logEvent(AnalyticsEvents.clubJoin, {AnalyticsParams.via: via});
        }
      }
    } catch (e) {
      debugPrint('[Funnel] reconcileClubs error: $e');
    }
  }

  /// 즉시 가입(초대 코드) 직후처럼 확정을 바로 반영하고 싶을 때. 실패하면 다음 조회 때 반영된다.
  Future<void> refreshClubsFromServer(String userId) async {
    try {
      final res = await ApiClient().dio.get('/groups/me');
      final data = res.data;
      if (data is List) await reconcileClubs(data, userId);
    } catch (_) {}
  }
}

/// 서버 통계 API(기존)로 내 게임 수를 가져온다. 새 API는 만들지 않는다.
/// `GET /games/users/:id/statistics` → personalGameCount + clubGameCount
Future<int?> fetchServerGameCount(String userId) async {
  try {
    final res = await ApiClient().dio.get('/games/users/$userId/statistics');
    final data = res.data;
    if (data is! Map) return null;
    final personal = data['personalGameCount'];
    final club = data['clubGameCount'];
    if (personal is! num || club is! num) return null;
    return personal.toInt() + club.toInt();
  } catch (_) {
    return null;
  }
}
