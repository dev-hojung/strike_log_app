import 'package:shared_preferences/shared_preferences.dart';

import '../../features/game/data/services/game_draft_repository.dart';
import '../../features/home/presentation/pages/home_dashboard_page.dart';
import 'auth_session.dart';
import 'auth_token_storage.dart';
import 'refresh_token_storage.dart';
import 'socket_service.dart';
import 'unread_notifications_service.dart';
import 'user_profile_cache.dart';

/// 로그인/로그아웃 시점에 유저 의존 상태를 일괄 정리하는 중앙 매니저.
///
/// 정적 캐시가 여러 곳에 흩어져 있어 각각 정리 누락이 발생하기 쉬워서
/// 한 함수로 모아 호출하도록 강제한다.
class SessionManager {
  SessionManager._();

  /// 세션 관련 모든 로컬 상태를 비운다. 로그아웃 / 401 / 재로그인 직전에 호출.
  static Future<void> clearAll() async {
    // 실시간 소켓 — 이전 세션 JWT로 연결이 남으면 계정 전환 후에도
    // 이전 유저의 방 이벤트를 계속 수신하므로 토큰 폐기 전에 끊는다.
    SocketService().disconnect();

    // 진행 중인 refresh/upgrade 응답이 새 세션에 저장되지 않게 세대를 올린다 (#124).
    AuthSession.instance.onSessionCleared();

    // 토큰 / 프로필 캐시. refresh 토큰도 함께 지운다 (#124).
    // ⚠️ refresh 성공 경로에서는 이 함수를 절대 호출하지 않는다 — 로그아웃·refresh 거부·재로그인 직전 전용.
    await AuthTokenStorage.clear();
    await RefreshTokenStorage.clear();
    await UserProfileCache.clear();

    // 전역 ValueNotifier 리셋
    UnreadNotificationsService.instance.reset();

    // 페이지 정적 캐시
    HomeDashboardPage.invalidateCache();

    // 유저-specific SharedPreferences 키
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('user_id');
    await prefs.remove('nickname');

    // 저장 실패한 게임 드래프트 — 기기가 유저 간 공유될 수 있으므로
    // 타 유저의 미저장 게임이 새 계정으로 업로드되는 사고 방지.
    await GameDraftRepository().clearAll();
  }
}
