# Core — 공통 인프라

## 목적
features 간 공유되는 인프라(HTTP/소켓/인증/캐시/로깅/에러/위젯/테마/상수)를 모은 디렉터리. feature 모듈이 직접 import해서 사용.

## constants/
- `app_colors.dart` — 다크/라이트 팔레트 (primary `#135BEC`)

## theme/
- `app_theme.dart` — Google Fonts Lexend, Material Symbols Icons

## services/
| 파일 | 역할 |
|------|------|
| `api_client.dart`              | Dio 싱글톤. Authorization 헤더 자동 부착, 401 가드 + `onUnauthorized` 콜백 |
| `socket_service.dart`          | Socket.IO 싱글톤 (클럽 게임용). `connect/createRoom/joinRoom/sendScoreUpdate/startGame` |
| `auth_token_storage.dart`      | JWT 토큰 SharedPreferences 저장/조회 |
| `session_manager.dart`         | 로그인 직전 모든 캐시/토큰 정리 |
| `user_profile_cache.dart`      | 프로필 메모리 캐시 + prefetch |
| `unread_notifications_service.dart` | 미읽음 알림 카운트 전역 싱글톤 (홈 뱃지 동기화) |
| `fcm_service.dart`             | FCM 초기화 + 토큰 동기화 + 포어/백그라운드 메시지 처리 + 인앱 라우팅 (타입별 분기) |
| `share_capture.dart`           | RepaintBoundary 캡처 + share_plus 공유 |
| `app_logger.dart`              | 로컬 로그 래퍼, debug 전용·외부 전송 없음 (`captureError`, `info`) |
| `ads_service.dart`             | AdMob 싱글톤: UMP 동의 → ATT → SDK 초기화, 전면(`maybeShowInterstitial(placement)`), 배너 ID, 광고 이벤트 로그. debug/profile은 항상 Google 테스트 ID. `.env` `ADS_ENABLED=true`일 때만 동작 |
| `ad_policy.dart`               | 광고 정책 게이트(Bounce Tower와 동일 규격): 첫 세션 전면 금지, 광고 닫힘 후 최소 180초, 미로드 시 대기 없이 skip, 세션=콜드 스타트 또는 백그라운드 30분+. 저장 키 `ad_session_count`/`ad_last_background_at`/`ad_last_fullscreen_closed_at` |

### 광고 노출 지점 (업무 #18)
| 지점 | placement | 조건 |
|---|---|---|
| 게임 저장 성공 후(`GameSummaryPage` 개인 게임, `ClubGameSummaryPage` 내기 게임) | `game_save` | AdPolicy 통과 시. 저장 실패·체험판 만료 시 호출 안 함. 내기 방장은 `finishGame` 전송 뒤 호출(#320) |
| 하단 배너(홈·기록 탭) | `main_tab` | release 배너 ID가 비어 있으면 미표시. 점수 입력 화면에는 없음 |

- 내기방 생성/참여(`GameRoomPage`, 대기실): 전면 광고 없음 (#320에서 `bet_start` 제거, 저장 완료 시점으로 이동)
- 클럽 게임(내기 아님) 저장: 전면 광고 없음

### 광고 이벤트 Analytics 전송 (업무 #321)
`AdsService.log`(`AdEventLog`, 메모리 50건·진단 화면용)의 `sink`를 `main.dart`에서 `AdAnalyticsBridge.forward`에 연결한다.
내부 이름은 그대로 두고(진단 화면이 읽음), 전송할 때만 `ad_slot_*`로 바꾼다 — GA4가 AdMob에서 자동 수집하는 `ad_impression`과 섞이지 않게.
| 내부 이름 | 전송 이름 | 파라미터 |
|---|---|---|
| `ad_request` / `ad_loaded` / `ad_impression` | `ad_slot_request` / `ad_slot_loaded` / `ad_slot_impression` | `format`, `placement` |
| `ad_load_failed` / `ad_show_failed` | `ad_slot_load_failed` / `ad_slot_show_failed` | `format`, `placement`, `error_code`(0~99) |
| `ad_skipped` | `ad_slot_skipped` | `format`, `placement`, `reason` |
- 허용값: `format`=`banner`/`interstitial`, `placement`=`main_tab`/`game_save`/`preload`, `reason`=`first_session`/`cooldown`/`not_loaded`/`exempt`(플랫폼 관리자)/`not_initialized`/`no_consent`. 목록 밖 문자열은 `other`, 범위 밖 숫자는 제거.
- 보내지 않음: `error_domain`, `latency_ms`, 오류 메시지, 광고 단위 ID, 사용자·클럽·방 ID, 점수. `ADS_ENABLED`가 아니거나 Android/iOS가 아니면 건너뜀도 기록하지 않음.
- **한계:** 전면 광고 요청·로드는 미리 불러오기라 `placement=preload`로만 보인다. 지점별 지표는 노출 시도(`impression`+`skipped`+`show_failed`) 단계부터 본다. 수익 기준은 AdMob 콘솔이고, 이 계측은 비율 분배용이다(수집 꺼진 빌드·오프라인 손실로 AdMob 수치와 정확히 같지 않음).
- GA4 보고서에서 `placement`·`reason`·`format`으로 나누려면 이벤트 범위 맞춤 측정기준 등록이 필요하다(콘솔 작업, 대표).

## services/analytics/ — 퍼널 계측 (업무 #42)
Firebase Analytics(무료). 서버 집계 없음.
| 파일 | 역할 |
|---|---|
| `analytics_service.dart` | 싱글톤. **허용 목록** 이벤트·파라미터·화면·사용자 속성만 전송, 문자열 값은 코드값(`[a-z0-9_<+-]`, ≤20자)만 → 이메일·닉네임·점수·ID 차단. `setUserId` 없음. debug/profile은 수집 끔(`--dart-define=ANALYTICS_DEBUG=true`일 때만 켬) |
| `ad_analytics_bridge.dart` | 광고 내부 로그 → `ad_slot_*` 변환·허용값 정규화 (#321). 동기 함수, 전송은 unawaited |
| `funnel_tracker.dart` | `is_first`·`repeat_record_7d` 판정. 로컬 키 `funnel_*`. 첫 게임 후보만 기존 `/games/users/:id/statistics`로 서버 게임 수 확인(새 API 없음). 원칙: 누락 허용·중복 금지 |

| 이벤트 | 발생 지점 | 파라미터 |
|---|---|---|
| `sign_up` | `SignupPage` 가입 API 성공 | `method=email` |
| `login` | `LoginPage` 직접 로그인 성공 (자동 로그인 제외) | `method=email` |
| `game_start` | `FrameEntryPage` 첫 투구 입력 (게임당 1회) | `mode`, `is_first` |
| `game_complete` | `GameSummaryPage`/`ClubGameSummaryPage` 저장 성공 (드래프트 재전송 제외) | `mode`, `is_first`, `input_duration_bucket` |
| `repeat_record_7d` | 첫 완료 후 168시간 안 다음 완료 (평생 1회) | `days_since_first` |
| `club_create_request` | `CreateClubPage` 생성 **신청** 성공 (관리자 승인제). 확정 지표 아님 | — |
| `club_join_request` | `ClubJoinPage` 가입 **신청** 성공 (운영진 승인제). 확정 지표 아님 | `via=search` |
| `club_create` | 생성 **확정**: `/groups/me`에 내가 클럽장(`leader_id`)인 클럽이 새로 보일 때 | — |
| `club_join` | 가입 **확정**: `/groups/me`에 새 클럽이 보일 때 (승인제 승인·코드 즉시 가입 모두) | `via`=`search`/`code`/`other` |
| `ad_slot_*` | 광고 요청·로드·노출·건너뜀·실패 (#321, 위 "광고 이벤트 Analytics 전송" 참고) | `format`, `placement`, `reason`, `error_code` |
- 확정 판정은 `FunnelTracker.reconcileClubs` 한 곳: 홈 대시보드·클럽 탭의 `/groups/me` 응답을 로컬 `funnel_known_club_ids`(기기 밖으로 안 나감)와 비교. 첫 조회는 기준선만 저장(기존 클럽 미집계), 다른 계정 로그인 시 기준선 초기화, 동시 호출 직렬화. 코드 가입은 성공 직후 `/groups/me`를 1번 더 조회해 즉시 반영.
- GA4 퍼널에는 **확정 이벤트(`club_create`/`club_join`)만** 쓴다. 신청 이벤트는 "신청→확정 전환율" 보조 지표로만 본다.
- 사용자 속성 `has_club`(yes/no): 위 판정 때 함께 갱신.
- debug/profile 빌드는 가드 통과 후 페이로드를 `[Analytics] event …` / `screen_view …` / `user_property …` 로그로 출력(QA 확인용).
- 화면 이름: `AnalyticsScreens.all` 참고. 자동 screen_view·Analytics 광고 ID 수집·광고 개인화 신호는 Manifest/Info.plist에서 끔.

## errors/
- `api_error.dart` — `ApiErrorType` enum (network/timeout/server/client/unauthorized/unknown), `ApiError` 클래스 + `isRetryable`
- `api_error_classifier.dart` — `DioException` → `ApiError` 분류

## widgets/
- `main_container.dart` — 로그인 후 하단 네비 허브 (Home/History/Groups/Profile)
- `error_retry_view.dart` — 인라인 에러 + 재시도 카드 (타입별 아이콘·컬러, `isRetryable`일 때만 버튼)
- `ad_banner_slot.dart` — 하단 배너 슬롯(16dp 간격 + 1dp 구분선 + 50dp). 로드 실패 시 접힘
- `ad_diagnostics_page.dart` — 광고 진단(debug/profile 전용, 프로필 AppBar 🐞). 게이트 상태·디버그 옵션·최근 이벤트 50건

## 사용 패턴
```dart
try {
  await api.fetch();
} catch (e, st) {
  final err = ApiErrorClassifier.from(e, st);
  if (err.type != ApiErrorType.unauthorized) {
    AppLogger.captureError(e, stackTrace: st, context: 'xxx_fetch');
  }
  setState(() => _error = err);
}
// build에서
if (_error != null && _data == null) {
  return ErrorRetryView(error: _error!, onRetry: _retry);
}
```

## 알려진 미해결
- `SocketService.off(event, handler)` 핸들러별 시그니처 미지원 — 현재는 이벤트 전체 off만 가능
