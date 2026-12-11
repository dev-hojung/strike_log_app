# Strike Log — 소프트웨어 아키텍처 설계

> Sentry: 사용 안 함(2026-12-11 결정, #349). 본문의 Sentry 언급은 작성 당시 기록이다.

**작성 기준일:** 2026-07-22
**대상:** 앱 v1.0.4+39 (Flutter) / API (NestJS)
**레포:**
- 앱: `/Users/khj/develop/strike_log_app` — Flutter, Dart SDK `^3.6.0`
- API: `/Users/khj/develop/strike_log_api` — NestJS 11 + TypeORM 0.3 + MySQL(mysql2) + Socket.IO 4.8

> **문서 목적·범위.** 이 문서는 `docs/DEVELOPMENT_PLAN_2026-07.md`(개발 로드맵)와 `docs/PLANNING_REVIEW_2026-07.md`(기획 검토)를 **아키텍처 심도로 구체화**한다. 로드맵이 "무엇을 언제"라면, 이 문서는 "어떤 구조로, 왜, 어떻게 전환하는가"를 다룬다. 로드맵의 태스크·시퀀싱을 중복 복붙하지 않고 §7에서 매핑한다.
>
> **작성 원칙.** 모든 As-Is 서술은 2026-07-22 실제 코드 확인을 근거로 하며 `파일:라인`으로 인용한다. 문서와 코드가 모순되면 **코드를 진실로** 본다(이 원칙으로 정정한 사실은 §9와 각주에 명시). To-Be는 **1인 개발자가 유지보수 가능한 현실적 구조**를 지향하며, 과설계는 명시적으로 경계한다.

---

## 1. 아키텍처 원칙

이 프로젝트의 모든 구조적 결정은 아래 원칙을 우선순위 순서로 따른다. 충돌 시 위 항목이 이긴다.

1. **1인 유지보수성 우선 (Pragmatism over Purity).** 팀이 아니라 한 사람이 유지하는 코드베이스다. "교과서적으로 옳은" 계층·추상화라도 인지 비용이 이득을 넘으면 채택하지 않는다. Repository·UseCase·상태관리는 **이득이 확인된 곳에만** 도입한다(전면 도입 금지).
2. **점진적 진화 (Strangler, 신규부터).** 큰 리팩터는 한 번에 하지 않는다. 새 구조는 신규 feature와 파일럿 1개에서 먼저 검증하고, 기존 코드는 만질 때 함께 흡수한다. "동작하는 레거시"를 이유 없이 재작성하지 않는다.
3. **단방향 의존 (Presentation → Application → Domain → Data).** 의존은 항상 바깥에서 안으로만 흐른다. Domain(순수 모델·규칙)은 Flutter·Dio·NestJS를 몰라야 한다. 안쪽 레이어가 바깥을 import하면 규칙 위반이다.
4. **feature-first 모듈화, feature 간 직접 참조 금지.** 코드는 기술 레이어가 아니라 도메인 feature로 1차 분할한다(현행 `lib/features/*` 유지). feature는 서로를 직접 import하지 않고, 공유가 필요하면 `core/`로 승격한다.
5. **타입 안전 경계 (Typed at the edges).** 신뢰할 수 없는 입력(API 응답, 소켓 페이로드, 딥링크)은 시스템 진입 즉시 타입이 있는 모델로 봉인한다. `Map<String,dynamic>`은 경계 안쪽으로 새어 들어가지 않는다.
6. **명시적 신뢰 경계 (Deny by default).** 인증·인가·입력검증은 "허용 목록"으로 설계한다. 백엔드는 이미 전역 `JwtAuthGuard`(opt-out `@Public()`) 구조다 — 이 자세를 입력 검증(ValidationPipe)·결제 검증까지 확장한다.
7. **관측 가능성은 기능이다.** 에러·결제·실시간 이벤트는 "조용히 실패"하지 않는다. silent catch는 최소한 Sentry/Discord로 기록하고, 사용자에게는 재시도 경로를 준다.
8. **서버가 진실의 원천 (Server-authoritative).** 점수·순위·구독·결제 상태는 클라이언트를 신뢰하지 않는다. 실시간 방 상태는 이미 DB가 소유하고 소켓은 전송 계층일 뿐이다 — 이 경계를 유지·강화한다.

---

## 2. As-Is 현재 아키텍처

### 2.1 시스템 구성도

```mermaid
graph TB
  subgraph Client["Flutter 앱 (v1.0.4+39, Android 우선)"]
    UI["StatefulWidget 페이지<br/>(features/*/presentation)"]
    SVC["*ApiService / *Repository<br/>(features/*/data)"]
    DIO["ApiClient — Dio 싱글톤"]
    SOCK["SocketService — Socket.IO 싱글톤"]
    SP["SharedPreferences<br/>(user_id, JWT, 캐시)"]
  end

  subgraph Railway["Railway (현재 운영 인프라)"]
    API["NestJS 11 API<br/>strikelogapi-production.up.railway.app"]
    GW["GameRoomsGateway<br/>(Socket.IO)"]
    DB[("MySQL<br/>(Railway MySQL, migrationsRun:true)")]
  end

  subgraph External["외부 서비스"]
    FCM["Firebase Cloud Messaging"]
    ADMOB["Google AdMob"]
    SENTRY["Sentry (앱 전용)"]
    RESEND["Resend (이메일 OTP)"]
    DISCORD["Discord Webhook (5xx·문의 알림)"]
    SHOREBIRD["Shorebird (코드푸시)"]
  end

  UI --> SVC --> DIO -->|HTTPS + Bearer JWT| API
  UI --> SOCK -->|WS + handshake.auth.token| GW
  DIO --> SP
  API --> DB
  GW --> DB
  API --> FCM
  API --> RESEND
  API --> DISCORD
  Client --> ADMOB
  Client --> SENTRY
  Client -.패치.- SHOREBIRD
  FCM -.푸시.-> Client
```

> **정정 (코드 = 진실).** 프로젝트 메모리·로드맵은 인프라를 "Fly.io + PlanetScale(계획)"로 기록하나, **현재 실제 운영 백엔드는 Railway**다. 앱이 릴리스에서 하드코딩 폴백하는 운영 URL이 `https://strikelogapi-production.up.railway.app`이고(`lib/core/services/api_client.dart:41-42`), DB 접속은 Railway MySQL 플러그인 컨벤션인 `MYSQLHOST/MYSQLPORT/MYSQLUSER/MYSQLPASSWORD/MYSQLDATABASE` 환경변수로 읽는다(`app.module.ts:48-71`). Fly.io/PlanetScale은 **미실현 계획**이며, 이관 여부는 결정 사항이다(→ ADR-008, §9).

### 2.2 앱 계층 구조 (현재)

현재 앱은 명시적 레이어가 없는 **2계층(페이지 ↔ 서비스)** 구조다.

```mermaid
graph LR
  subgraph feature["features/&lt;name&gt;/"]
    P["presentation/pages<br/>StatefulWidget + 로컬 setState"]
    D["data/services<br/>*ApiService, *Repository<br/>data/models (수기 fromJson)"]
  end
  G["전역 싱글톤<br/>ApiClient · SocketService<br/>*Cache · *Service (core/services)"]
  P -->|직접 new| D
  P -->|직접 new| G
  D --> G
```

**검증된 사실:**

- **상태관리 라이브러리 없음.** `StatefulWidget` + `setState` + 로컬 state. Provider/BLoC/Riverpod 미설치(`pubspec.yaml:30-58`에 없음). 세션은 SharedPreferences(`user_id`) + `AuthTokenStorage`.
- **페이지가 서비스를 직접 인스턴스화.** 프레젠테이션 20개 페이지가 `*ApiService()`를 직접 `new` 한다(grep 확인). 예: `GameHistoryPage`가 `GameApiService`·`ApiClient`를 직접 import·호출(`game_history_page.dart:8,12`). DI 컨테이너·주입 경계 없음.
- **`Map<String,dynamic>`가 178곳**(grep, `lib/` 전역). 모델 클래스는 있으나 **수기 `fromJson`(26개)**이고 freezed/json_serializable 미도입(`pubspec.yaml`). 예: `GameApiService.fetchGameDetail`이 `Map<String,dynamic>.from(data)` 후 수기 파싱(`game_api_service.dart:28-31`).
- **네트워크 경계는 비교적 견고.** `ApiClient`(Dio 싱글톤, `api_client.dart:11-13`)가 Authorization 자동 부착 + 401 인터셉터 + 중복 로그아웃 가드(`:72-97`) + 릴리스에서 body 로깅 차단(`:101-106`). `GameSaveService`는 사실상 Repository 역할 — 3회 재시도·백오프·`DioException` 분류(`game_save_service.dart:67-193`). 즉 "레이어 이름"만 없을 뿐 일부 서비스는 이미 Repository 수준이다.
- **에러 처리 유틸은 존재하나 적용이 불균일.** `core/errors/`의 `ApiError`/`ApiErrorClassifier` + `ErrorRetryView` 위젯이 표준 패턴을 제공(`core/README.md:24-48`)하지만 모든 페이지가 쓰지는 않는다.
- **이미지 = base64 Data URI 인라인.** `ImageUploadService.toBase64DataUri`가 압축 후 `data:image/jpeg;base64,...` 문자열을 만들어 PATCH 본문에 그대로 실음(`image_upload_service.dart:41-62`). 서버는 이를 `LONGTEXT` 컬럼에 저장(mig `1783-ExpandProfileImageColumn`).

### 2.3 앱 라우팅 & 전역 상태 (현재)

- **`Navigator.push`/`pop` 직접 호출 52곳**(grep). named route·go_router 없음.
- **`MainContainer`가 bottom-nav 허브** — `IndexedStack`으로 홈/기록/클럽/프로필 4탭 유지(`main_container.dart:221-247`), 중앙 FAB로 `GameModePage` push(`:228-237`).
- **전역 상태를 우회 메커니즘으로 대체.** 진짜 앱 전역 상태 계층이 없어 세 가지 우회 장치가 그 역할을 대신한다:
  1. `appNavigatorKey`(GlobalKey) — context 없이 푸시 탭에서 라우팅(`main.dart:38`).
  2. `appRouteObserver`(RouteObserver) + `MainContainer`의 `RouteAware.didPopNext` — 다른 라우트가 pop되어 돌아오면 `HomeDashboardPage.invalidateCache()` 후 `UniqueKey`로 페이지 강제 재생성(`main_container.dart:81-91,221-226`). 즉 "페이지 통째 재빌드 = 새로고침" 방식.
  3. `ApiClient.onUnauthorized`/`onClubTrialExpired` 정적 콜백을 `main.dart`에서 배선(`main.dart:69-86`) — 401→강제 로그아웃, 403 `club_trial_expired`→다이얼로그.
  4. 소수의 도메인 싱글톤이 `ValueNotifier`로 전역 뱃지 동기화(`UnreadNotificationsService`, `PendingJoinRequestsService` → `main_container.dart:330`의 `ValueListenableBuilder`).

### 2.4 백엔드 아키텍처 (현재)

```mermaid
graph TB
  subgraph Nest["NestJS 11 (전역 가드 체인: Throttler → JwtAuth)"]
    direction TB
    MAIN["main.ts<br/>enableCors() 오픈 · 10mb body · Swagger /api<br/>ValidationPipe 미적용(TODO)"]
    subgraph Modules["Feature Modules (app.module.ts:73-83)"]
      AUTH["auth<br/>JwtStrategy · JwtAuthGuard · ClubAccessGuard"]
      USERS["users"]
      GROUPS["groups<br/>+ club-events · trial-reminder"]
      GAMES["games · game-series"]
      ROOMS["game-rooms<br/>Gateway(WS)"]
      NOTI["notifications · push(FCM)"]
      BADGES["badges"]
      CHAL["challenges"]
      EMAIL["email(OTP·Resend)"]
      MISC["inquiries · system-notices"]
    end
    COMMON["common<br/>AllExceptionsFilter(5xx→Discord)<br/>admin.ts(ADMIN_USER_IDS)"]
  end
  DB[("MySQL<br/>~28 migrations, migrationsRun:true")]
  Modules --> DB
  ROOMS --> DB
```

**검증된 사실:**

- **전역 가드 체인.** `APP_GUARD`에 `ThrottlerGuard` → `JwtAuthGuard` 순서 등록(`app.module.ts:86-93`). 인증은 **전역 deny, `@Public()`로 opt-out**(`jwt-auth.guard.ts:17-22`). Throttle이 인증보다 먼저.
- **설정/시크릿.** DB·JWT는 전역 `ConfigModule`/`ConfigService`(`app.module.ts:26-37`)로, 그 외(ADMIN_USER_IDS, Discord webhook, FCM, 이메일)는 **원시 `process.env` 직접 접근 27곳/9파일**로 혼재.
- **TypeORM.** `forRootAsync` + `migrationsRun:true`(부팅 시 마이그레이션 자동 실행, `app.module.ts:67`). `synchronize`는 비프로덕션 + 명시 플래그일 때만. 마이그레이션 ~28개, `InitBaseline`부터 `1805-AddInviteCodeToGroups`까지 순차.
- **RBAC는 선언적 가드가 아니라 서비스 레이어 명령형.** `@Roles()`/`RolesGuard` **없음**. 그룹 역할은 `GroupRole` enum OWNER(클럽장) > STAFF(운영진) > MEMBER(일반) + 수치 랭크(`group-member.entity.ts:13-26`)이고, 강제는 `GroupsService.assertOwner`(`:609-615`)·`assertStaffOrAbove`(`:620-626`)를 각 서비스 메서드에서 **호출**하는 방식(~10곳). 플랫폼 슈퍼유저는 `isPlatformAdmin(userId)` — 콤마구분 env `ADMIN_USER_IDS` 조회(`common/admin.ts:6-15`).
- **실시간 게이트웨이(DB-backed + 인메모리 하이브리드).** `GameRoomsGateway`(`@WebSocketGateway({cors:true})`, `game-rooms.gateway.ts:40-41`). 핸드셰이크 `handshake.auth.token` JWT 검증→`client.data.user`(`:64-100`). 이벤트: `createRoom/joinRoom/updateScore/leaveRoom/startGame/updateHandicap/suggestHandicaps/finishGame/assignTeam/autoAssignTeams`(`:189-497`). **방/참가자 상태는 DB(`game_rooms`, `game_room_participants`)가 소유**하고, 소켓은 인메모리 `roomClients`/`clientUserMap`으로 팬아웃만(`:46,50`). 좀비 정리: `handleDisconnect`가 즉시 제거 대신 `disconnected_at` 유예(`:102-132`), 30초 grace(`game-rooms.service.ts:89`) + `@Cron('*/30s') cleanupStalePeers`(`gateway:164-187`).
- **결제 없음(확인됨).** `subscription_status` enum(`trial/active/expired/cancelled`)과 계정·클럽 단위 `*_trial_expires_at`은 존재하나, **Google Play Billing/App Store 영수증 검증 서버 코드가 전무**. class-validator·billing 라이브러리 모두 package.json에 없음. `ACTIVE`는 오직 플랫폼 어드민이 만든 클럽에만 부여되고, 사용자가 결제로 전환하는 경로가 없다(`groups.service.ts:248-303,461-480`). 앱 쪽은 만료 시 403→`TrialExpiredDialog`→문의 폼으로만 유도(`main.dart:81-86`, inquiry feature).
- **관측성.** `AllExceptionsFilter`가 5xx만 Discord 알림(`all-exceptions.filter.ts:43-57`), `/health`(`app.controller.ts:38-42`). **백엔드 Sentry 없음**(앱만 있음). 구조화 로깅 없이 `console.log/error` 30여 곳 잔존.
- **테스트/CI.** 유닛 spec 6개, **e2e 없음**(supertest 미사용), **CI(.github/workflows) 없음**.

### 2.5 현재 아키텍처의 구조적 문제 (요약)

| # | 문제 | 근거 | 영향 |
|---|------|------|------|
| P1 | 상태 계층 부재 → "페이지 재생성=새로고침" 우회 | `main_container.dart:81-91` (didPopNext + UniqueKey) | 화면 재진입마다 중복 네트워크 호출, 페이지 간 동기화 수동 |
| P2 | 라우팅 진입점 부재 | `Navigator.push` 52곳, go_router 없음 | 딥링크(초대→설치→가입)·푸시 라우팅·웹 URL 불가 |
| P3 | 타입 미봉인 | `Map<String,dynamic>` 178곳, 수기 fromJson 26 | 필드 오타·누락이 런타임 에러, 기능 증가 시 취약 |
| P4 | 페이지↔서비스 직결(DI 없음) | 20개 페이지가 `*ApiService()` 직접 new | 테스트 대역 주입 불가, 목킹 어려움 |
| P5 | 이미지 base64 인라인 | `image_upload_service.dart:41-62`, LONGTEXT | DB 비대·조회 성능·CDN 부재, 미디어 확장 불가 |
| P6 | 입력 검증 전역 부재 | `main.ts:32` ValidationPipe TODO, class-validator 미설치 | 임의 페이로드 수신, 신뢰 경계 구멍 |
| P7 | 수익 파이프라인 미구현 | 결제 서버 코드 전무 | 구독 매출 경로 없음(광고 의존) |
| P8 | 관측·검증 공백 | 백엔드 Sentry·구조화로그·CI·e2e 없음 | 회귀 자동감지 불가, 원인 유실 |

---

## 3. To-Be 목표 아키텍처 — 앱

### 3.1 레이어링

목표는 **4계층 단방향 의존**이다. 단, 원칙 1·2에 따라 **모든 화면에 전 계층을 강제하지 않는다** — 아래 "적용 강도" 규칙을 함께 둔다.

```mermaid
graph TB
  subgraph Pres["Presentation (features/*/presentation)"]
    W["Widget / Page (ConsumerWidget)"]
  end
  subgraph App["Application (features/*/application)"]
    N["Notifier / AsyncNotifier<br/>화면 상태 + 유스케이스 조합"]
  end
  subgraph Dom["Domain (features/*/domain)"]
    M["모델 (freezed, 불변)"]
    R["Repository 인터페이스 (abstract)"]
    RULE["순수 규칙 (BowlingScorer 등)"]
  end
  subgraph Data["Data (features/*/data)"]
    IMPL["Repository 구현"]
    DS["DataSource (Remote: Dio / Socket, Local: SharedPreferences)"]
    DTO["DTO (json_serializable) ↔ 모델 매핑"]
  end
  W --> N --> R
  N --> M
  R -.구현.- IMPL
  IMPL --> DS --> DTO
  DTO --> M
  RULE --- M
```

**의존 방향 규칙(강제):** `Presentation → Application → Domain ← Data`. Domain은 아무것도 import하지 않는 순수 계층(Dart core만). Data는 Domain의 Repository 인터페이스를 구현하며 Domain을 import하지만, Domain은 Data를 모른다. Presentation은 Data를 직접 만지지 않는다(오늘의 P4를 깨는 핵심).

**적용 강도(과설계 경계 — 원칙 1):**

- **Domain Repository 인터페이스는 "교체·모킹·오프라인 캐시가 실제로 필요한" feature에만** 둔다(game, group, home). 단순 CRUD 한두 개짜리 feature(help, legal, system_notices)는 서비스 1개로 충분 — 인터페이스를 강제하지 않는다.
- **UseCase 클래스를 남발하지 않는다.** 유스케이스는 대부분 Application의 Notifier 메서드로 충분하다. 별도 `UseCase` 객체는 (a) 여러 Repository를 오케스트레이션하거나 (b) 여러 화면이 재사용할 때만 추출한다. 예: `RetryPendingDraftsUseCase`(현재 `main_container.dart`에 인라인).
- **`BowlingScorer`는 이미 이상적인 Domain 규칙**(순수 함수, `features/game/data/bowling_scorer.dart`) — To-Be에서 위치만 `domain/`으로 옮기고 로직은 유지한다.

### 3.2 상태관리 — Riverpod (부분 도입 → 목표 상태)

**결정: Riverpod (riverpod 3.x, code-gen `@riverpod`).** (→ ADR-001)

**왜 Bloc이 아니라 Riverpod인가.**

- **보일러플레이트 비용.** Bloc은 화면마다 Event·State 클래스 + 이벤트 매핑을 요구한다. 1인 개발에서 화면 수십 개에 이 비용은 과하다. Riverpod은 `AsyncNotifier` 하나로 로딩/데이터/에러 3상태(`AsyncValue`)를 공짜로 얻는다 — 지금 각 페이지가 수기로 관리하는 `_loading/_error/_data` boolean 3종 세트(`game_history_page.dart` 패턴)를 그대로 대체.
- **DI가 내장.** Riverpod의 Provider 그래프가 곧 DI 컨테이너다. 별도 get_it 없이 P4(페이지↔서비스 직결)를 해소하고, 테스트에서 `ProviderScope(overrides:...)`로 Repository 대역 주입이 자연스럽다.
- **점진 도입에 강함.** Riverpod은 위젯 트리 어디서든 `ProviderScope` 하위면 동작한다 — 앱 전체를 한 번에 바꿀 필요 없이 **화면 1개부터** 얹을 수 있다(원칙 2). Bloc도 가능하나 Riverpod이 마찰이 더 적다.
- **기존 `ValueNotifier` 싱글톤과 공존.** `UnreadNotificationsService` 등은 `NotifierProvider`로 자연 이관되거나, 급하지 않으면 당분간 공존 가능.

**Provider 계층 구조:**

```mermaid
graph TB
  subgraph Global["앱 전역 (앱 수명 동안 유지)"]
    SESSION["sessionProvider<br/>(로그인/JWT/userId)"]
    APICLIENT["apiClientProvider (Dio)"]
    SOCKET["socketServiceProvider"]
    SUBSCR["clubAccessProvider<br/>(구독/체험 상태)"]
  end
  subgraph Repo["Repository providers"]
    GREPO["gameRepositoryProvider"]
    GRREPO["groupRepositoryProvider"]
    HREPO["homeRepositoryProvider"]
  end
  subgraph Screen["화면 상태 (autoDispose 기본)"]
    HIST["gameHistoryNotifier (AsyncNotifier)"]
    DASH["homeDashboardNotifier"]
    ROOM["gameRoomNotifier (소켓 구독)"]
  end
  APICLIENT --> GREPO --> HIST
  SESSION --> SUBSCR
  GREPO --> DASH
  SOCKET --> ROOM
```

**화면 상태 vs 앱 전역 상태 구분 규칙:**

- **앱 전역(수명 = 앱):** 세션/인증, 구독 상태, 미읽음 알림 카운트, DI 뿌리(ApiClient·SocketService). `keepAlive`.
- **화면 상태(수명 = 화면):** 목록·상세·입력 폼. **`autoDispose` 기본** — 화면을 떠나면 폐기. 이로써 오늘의 "재진입 시 중복 호출" 문제(P1)를 명시적 캐시 정책으로 대체한다.
- **`didPopNext` + `UniqueKey` 새로고침 해킹 제거:** 저장 후 갱신은 `ref.invalidate(homeDashboardNotifier)`로 선언적 처리 → `main_container.dart:81-91`의 RouteObserver 우회가 사라진다.

**AsyncNotifier 패턴(예시 형태):**

```dart
@riverpod
class GameHistoryNotifier extends _$GameHistoryNotifier {
  @override
  Future<List<GameHistoryItem>> build() =>
      ref.watch(gameRepositoryProvider).fetchHistory();

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(
        () => ref.read(gameRepositoryProvider).fetchHistory());
  }
}
```

> **로드맵 정합성.** `DEVELOPMENT_PLAN_2026-07.md`는 상태관리 전면 도입을 "지금은 보류"로 둔다(§2). 이 문서는 **목표 상태**로 Riverpod을 정의하되, §7 마이그레이션에서 라우팅 이후 **파일럿 1개 → 신규 feature 우선 → 점진 확대**로 시퀀싱한다. 즉 "목표는 Riverpod, 전환은 점진적"으로 로드맵과 모순되지 않는다.

### 3.3 라우팅 — go_router + 딥링크

**결정: go_router.** (→ ADR-002) 이것이 **가장 먼저 갚아야 할 선행 리팩터**다(딥링크·웹·푸시 라우팅의 공통 선결조건, P2).

```mermaid
graph TB
  ROOT["GoRouter (redirect: 인증 가드)"]
  ROOT --> LOGIN["/login"]
  ROOT --> SHELL["ShellRoute → MainContainer (bottom-nav 유지)"]
  SHELL --> HOME["/home"]
  SHELL --> HISTORY["/history"]
  SHELL --> GROUPS["/groups"]
  SHELL --> PROFILE["/profile"]
  ROOT --> GAME["/game/mode → /game/frame → /game/summary"]
  ROOT --> INVITE["/invite/:code (딥링크 진입)"]
  ROOT --> NOTIROUTE["/n/:type/:id (푸시 탭 라우팅)"]
```

- **`ShellRoute`로 `MainContainer` 탭 유지.** 4탭은 Shell 하위 라우트가 되고, `IndexedStack` 대신 go_router의 `StatefulShellRoute`로 탭별 네비게이션 스택을 독립 보존한다.
- **인증 가드는 `redirect`로 중앙화.** 오늘 `main.dart`에 흩어진 자동로그인 판정·401 리다이렉트(`main.dart:69-103`)를 `GoRouter.redirect` 한 곳으로 모은다. `sessionProvider`(§3.2) 상태를 읽어 미인증→`/login`.
- **딥링크(초대코드→가입).** `app_links` 패키지로 `strikelog.xyz/invite/{code}`(Android App Links / iOS Universal Links) 수신 → `/invite/:code` 라우트 → 미로그인 시 세션 보관 후 가입 완료 시점에 `joinByInviteCode` 자동 소비(백엔드 API는 이미 존재: `POST /groups/join-by-code`). 도메인 검증 파일(`assetlinks.json`, `apple-app-site-association`)은 strikelog.xyz에서 호스팅.
- **푸시 라우팅 통합.** 현재 `FcmService`가 타입별 인앱 라우팅을 자체 분기(`core/README.md:21`)하고 `appNavigatorKey`로 push한다 — 이를 `/n/:type/:id` deep-link로 통일해 "알림 탭 = URL 이동" 한 경로로 수렴시킨다. `appNavigatorKey`는 go_router의 `router.go()`로 대체.

### 3.4 타입 안전 — freezed + json_serializable

**결정: freezed(불변 모델·union) + json_serializable(직렬화).** (→ ADR-003)

```mermaid
graph LR
  API["API 응답 (JSON)"] --> DTO["*Dto (json_serializable)<br/>data/ 계층"]
  DTO -->|"toDomain() 매핑"| MODEL["도메인 모델 (freezed, 불변)<br/>domain/ 계층"]
  MODEL --> UI["Presentation"]
  SOCK["소켓 페이로드"] --> SDTO["RoomStateDto"] --> MODEL
```

- **DTO ↔ 모델 경계.** `data/`의 DTO는 서버 JSON 스키마와 1:1(서버 필드명 그대로), `domain/`의 freezed 모델은 앱이 쓰기 좋은 형태. 매핑은 DTO의 `toDomain()`에 격리 → 서버 스키마 변경 파장을 Data 계층에 가둔다.
- **`Map<String,dynamic>` 제거 대상 178곳**을 **신규부터 우선, 기존은 만질 때** 봉인(원칙 2·5). 저위험 점진 작업.
- **소켓 페이로드도 타입 봉인.** `SocketService`가 지금 emit/on을 raw Map으로 다룸(`socket_service.dart:99-207`) — `RoomStateDto`/`ScoreUpdateDto`로 봉인해 실시간 경로의 필드 오타를 컴파일 타임에 잡는다.
- **union으로 결제/구독 상태 모델링.** `SubscriptionStatus`(trial/active/expired/cancelled)를 freezed union 또는 enhanced enum으로 — UI 분기의 exhaustiveness를 컴파일러가 보장.

### 3.5 네트워크 / 에러 처리

```mermaid
graph TB
  N["Notifier"] --> R["Repository (도메인 인터페이스)"]
  R --> RES["Result&lt;T&gt; = Ok(T) | Err(AppError)"]
  R --> IMPL["RepositoryImpl"]
  IMPL --> RDS["RemoteDataSource (Dio)"]
  IMPL --> LDS["LocalDataSource (SharedPreferences 캐시)"]
  RDS --> INT["Dio Interceptors<br/>인증 · 재시도 · 로깅 · 에러분류"]
```

- **ApiClient는 유지, Repository 경계를 새로 세운다.** `ApiClient`(Dio 싱글톤)의 인터셉터 자산(401 가드·로깅 차단, `api_client.dart:72-106`)은 그대로 재사용. 다만 페이지가 Dio를 직접 호출하는 대신 **RemoteDataSource → RepositoryImpl → Notifier** 경로로 흐른다.
- **에러는 `Result<T, AppError>`로 명시.** 예외를 UI까지 던지는 대신(현재 `game_api_service.dart:19-21`이 `throw Exception`) Repository가 `Result`를 반환. 기존 `ApiErrorType`/`ApiErrorClassifier`(`core/errors/`)를 `AppError`로 승격해 재사용 — 새 개념을 만들지 않는다(원칙 1). `Either` 대신 경량 `sealed class Result`로 Dart 3 패턴매칭 활용(과한 함수형 라이브러리 도입 지양).
- **인터셉터 표준화.** (1) 인증(현행), (2) 재시도 — 현재 `GameSaveService`에만 있는 백오프 재시도(`game_save_service.dart:67-119`)를 **멱등 GET에 한해** 인터셉터로 승격, (3) 로깅(현행 릴리스 차단 유지), (4) `club_trial_expired` 403 → 콜백(현행).
- **캐싱·오프라인.** `LocalDataSource`(SharedPreferences)로 홈 대시보드·클럽 목록 등 **읽기 위주 화면에 stale-while-revalidate**. 오늘 이미 존재하는 `GameDraftRepository`(오프라인 드래프트, `game_draft_repository.dart`)·`UserProfileCache`가 이 패턴의 선례 — 이를 표준화한다. 전면 오프라인 DB(Drift 등)는 **도입하지 않는다**(과설계 — 현재 요구엔 SharedPreferences 캐시로 충분).

### 3.6 DI (의존성 주입)

- **Riverpod Provider 그래프 = DI 컨테이너.** 별도 라이브러리(get_it/injectable) 없이 Provider로 해결(원칙 1: 도구 수 최소화). `apiClientProvider`·`socketServiceProvider`·`*RepositoryProvider`가 주입 지점.
- **싱글톤 정적 접근 제거의 점진 경로.** 오늘의 `ApiClient()`·`SocketService()` 팩토리 싱글톤은 당분간 유지하되, Provider가 그것을 감싸 반환 → 신규 코드는 Provider만 의존. 정적 접근을 한 번에 없애지 않는다.

### 3.7 모듈 경계 & 의존 규칙

```mermaid
graph TB
  subgraph features
    game --> core
    group --> core
    home --> core
    game -.금지.-> group
  end
  core["core/ (공유 인프라: services/widgets/theme/errors)"]
```

- **feature 간 직접 import 금지(원칙 4).** 오늘 `MainContainer`(core)가 여러 feature 페이지를 import하는 건 허브라서 허용되나, feature끼리는 서로를 몰라야 한다. 공유가 필요하면 `core/`로 승격하거나, feature가 노출하는 **공개 배럴(barrel) 파일**만 통해 참조.
- **`core/`는 도메인 로직을 담지 않는다.** 순수 공유 인프라(HTTP/소켓/인증/캐시/에러/위젯/테마)만. 도메인 규칙은 각 feature `domain/`에.
- **경계 강제 자동화(선택).** `dart_code_metrics` 혹은 커스텀 lint로 "feature A가 feature B의 내부를 import" 금지 규칙 — CI에서 검사(§6).

---

## 4. To-Be 목표 아키텍처 — 백엔드 & 실시간

### 4.1 모듈 경계 & 입력 검증

현행 모듈 분할(auth/users/groups/games/game-rooms/notifications/badges/challenges/email/inquiries/system-notices)은 **건전하며 유지**한다. 강화 포인트만 다룬다.

- **전역 `ValidationPipe` 도입 (신뢰 경계 마지막 구멍, P6).** `class-validator`+`class-transformer` 추가 → 전 DTO 데코레이터 정리 → `app.useGlobalPipes(new ValidationPipe({whitelist:true, forbidNonWhitelisted:true, transform:true}))`. `main.ts:32`의 "도입 예정" 주석을 해소. 오늘 서비스 레이어에 흩어진 화이트리스트 방어(`main.ts:33` 주석이 언급)를 경계로 끌어올린다.
- **CORS 오픈 축소.** `enableCors()`(`main.ts:25`)를 앱 Origin/딥링크 도메인 화이트리스트로 제한.
- **`groups` 모듈 비대화 관찰.** groups가 클럽·이벤트·구독·초대까지 떠안아 서비스가 커지고 있다(`groups.service.ts` 600+줄). 결제/구독을 별도 `billing` 모듈로 분리(§4.3)해 groups의 책임을 줄인다.

### 4.2 auth / RBAC 재설계 (선언적 가드로 승격)

현행 명령형 `assertOwner`/`assertStaffOrAbove`(P: 서비스 곳곳 호출)를 **선언적 가드 + 데코레이터**로 승격한다.

```mermaid
graph LR
  REQ["요청"] --> THR["ThrottlerGuard"] --> JWT["JwtAuthGuard (@Public opt-out)"]
  JWT --> ROLE["GroupRoleGuard<br/>@GroupRoles(OWNER|STAFF)"]
  ROLE --> CTRL["Controller"]
```

- **`@GroupRoles(OWNER)` / `@GroupRoles(STAFF)` 데코레이터 + `GroupRoleGuard`.** 가드가 라우트 파라미터의 `:groupId`와 `req.user.id`로 멤버십·랭크를 조회해 판정 — 오늘의 `assertStaffOrAbove` 로직을 가드로 이동. 플랫폼 어드민 바이패스는 가드 안에서 처리. 서비스는 순수 비즈니스 로직만 남는다.
- **`ADMIN_USER_IDS` env 리스트 → DB 기반 role 승격 검토.** 현재 슈퍼유저가 env 콤마 문자열(`common/admin.ts:6-15`)이라 배포 없이 변경 불가. 사용자 테이블 `is_platform_admin` 컬럼 or 별도 role로 이관(선택, 저우선).

### 4.3 결제 (Play Billing) 서버 영수증 검증 — 신설

**현재 결제 서버 코드가 전무하므로(P7), 구독 매출 파이프라인을 신설한다.** (→ ADR-005) Android 우선(Play Billing), iOS는 출시 시 App Store 추가.

```mermaid
sequenceDiagram
  participant App as Flutter (in_app_purchase)
  participant Play as Google Play Billing
  participant API as NestJS /billing
  participant G as Play Developer API
  participant PubSub as Pub/Sub (RTDN)
  participant DB as MySQL

  App->>Play: 구독 상품 구매
  Play-->>App: purchaseToken
  App->>API: POST /billing/verify {productId, purchaseToken}
  API->>G: purchases.subscriptionsv2.get(token)
  G-->>API: 구독 상태(활성/만료/자동갱신)
  API->>DB: subscription_status=ACTIVE, expires_at 저장
  API-->>App: 200 (구독 활성)
  Note over Play,PubSub: 이후 갱신/해지/환불
  Play->>PubSub: Real-time Developer Notification
  PubSub->>API: POST /billing/rtdn (검증된 push)
  API->>G: 재조회로 상태 확정
  API->>DB: expires_at 연장 / EXPIRED / CANCELLED
```

**통합 지점(현행 스키마 재사용):**

- 검증 결과를 기존 `subscription_status` enum + `*_trial_expires_at` 컬럼(baseline)에 기록 → **오늘의 게이팅 로직(`hasActiveClubAccess`, `ClubAccessGuard`, 소켓 게이트)을 그대로 재사용**한다. 즉 "돈 내는 문"만 다는 것이지 게이팅을 새로 짜지 않는다(원칙 1).
- **서버 권위(원칙 8).** 클라가 보낸 `purchaseToken`을 신뢰하지 않고 항상 Play Developer API로 재검증. `ACTIVE`는 검증 성공 시에만 부여(오늘은 어드민만 부여 가능 → 결제로 자동화).
- **RTDN(Real-time Developer Notifications)**로 갱신·해지·환불·유예를 Pub/Sub push로 수신 → `/billing/rtdn`에서 재조회 후 상태 확정. 현재 enum에 있으나 한 번도 기록되지 않는 `CANCELLED`가 여기서 실제로 쓰인다.
- **과금 주체 결정은 기획(§9 열린 질문)** — 개인 구독 vs 클럽장 클럽 단위. 스키마는 이미 계정(`users.club_trial_*`)·클럽(`groups.subscription_*`) 양쪽에 필드가 있어 **두 모델 모두 수용 가능**. 아키텍처는 어느 쪽이든 `billing` 모듈이 검증→상태기록하는 구조로 동일.
- **새 `billing` 모듈:** `billing.controller.ts`(verify, rtdn), `billing.service.ts`(Play Developer API 클라이언트, 상태 전이), `purchase.entity.ts`(purchaseToken·orderId·상태 이력 — 멱등성·감사용). 서비스 계정 키는 ConfigModule 시크릿.

### 4.4 소켓 게이트웨이 재설계

현행 게이트웨이는 이미 **DB-backed 방 상태 + 30초 grace + 30초 cleanup cron**으로 좀비 참가자를 처리한다(로드맵이 "이미 해결"로 기록한 항목, `game-rooms.gateway.ts:102-187`). 재설계는 재작성이 아니라 **강건화 + 수평 확장 대비**다.

```mermaid
graph TB
  subgraph now["현재 (단일 인스턴스)"]
    C1["client"] --> GW1["Gateway<br/>인메모리 roomClients/clientUserMap"]
    GW1 --> DB1[("MySQL 방 상태")]
  end
  subgraph future["수평 확장 시 (다중 인스턴스)"]
    C2["client"] --> GW2["Gateway A"]
    C3["client"] --> GW3["Gateway B"]
    GW2 --> REDIS["Socket.IO Redis Adapter<br/>(cross-instance fanout)"]
    GW3 --> REDIS
    GW2 --> DB2[("MySQL 방 상태 = 진실")]
    GW3 --> DB2
  end
```

- **client↔user 매핑 강건화.** 인메모리 `roomClients`/`clientUserMap`(`:46,50`)은 프로세스 재시작 시 소실된다(방 상태는 DB라 복원됨). 재연결 시 클라가 `roomId`+`userId`로 재-join하면 서버가 `disconnected_at`을 해제하고 소켓 맵을 재구성하는 **명시적 재연결 핸들러**를 표준화(부분 존재 → 회귀 테스트로 봉인).
- **수평 확장 선결조건: Socket.IO Redis Adapter.** 지금은 단일 인스턴스라 인메모리 팬아웃으로 충분하나, Railway 인스턴스를 2개 이상으로 늘리는 순간 방이 인스턴스별로 쪼개진다. **확장 결정 시점에** `@socket.io/redis-adapter` 도입(그 전엔 도입하지 않음 — 과설계 경계).
- **소켓 페이로드 검증.** HTTP의 ValidationPipe와 대칭으로, 게이트웨이 핸들러 입력도 DTO+검증(현재 raw object). 특히 `updateScore`는 서버가 점수 상한·프레임 규칙을 재검증(클라 신뢰 금지, 원칙 8).

### 4.5 마이그레이션 운영 & 설정/시크릿

- **`migrationsRun:true` 리스크 관리.** 부팅 시 자동 실행(`app.module.ts:67`)은 배포 자동화엔 편하나, **롤백 불가한 마이그레이션이 부팅을 막을** 위험이 있다. CI에서 `migration:run`+`migration:revert` 왕복 검증을 게이트로(§6), 프로덕션은 배포 전 마이그레이션 dry-run 로그 확인.
- **시크릿 일원화.** 현재 ConfigModule(DB/JWT) + 원시 `process.env`(admin/discord/fcm/email) 혼재(27곳). **전부 ConfigModule/ConfigService 경유로 통일** + 부팅 시 필수 env 검증(joi/zod 스키마) → 배포 시점에 누락을 조기 실패시킨다.

---

## 5. 인프라 & 배포 아키텍처

```mermaid
graph TB
  subgraph dev["개발 (dev)"]
    DL["로컬 Flutter (10.0.2.2/127.0.0.1:3001)"]
    DAPI["로컬 NestJS :3001 + 로컬 MySQL"]
  end
  subgraph prod["운영 (prod) — 현재 Railway"]
    PAPI["NestJS (Railway)<br/>strikelogapi-production.up.railway.app"]
    PDB[("MySQL (Railway)<br/>MYSQL* env")]
    PAPI --> PDB
  end
  subgraph ext["관리형 외부 서비스"]
    FCM["Firebase FCM"]
    ADMOB["AdMob"]
    SENTRY["Sentry (앱)"]
    RESEND["Resend (OTP)"]
    DISCORD["Discord (알림)"]
    STORE["Play Console / App Store"]
    R2["오브젝트 스토리지 (To-Be: R2/S3)"]
  end
  APP["Flutter 앱"] -->|dart-define API_BASE_URL| PAPI
  APP --> FCM --> PAPI
  APP --> ADMOB
  APP --> SENTRY
  PAPI --> RESEND
  PAPI --> DISCORD
  APP -.코드푸시.- SHOREBIRD["Shorebird"]
  APP -.To-Be presigned PUT.- R2
  PAPI -.To-Be presigned 발급.- R2
```

**현재 스택(코드 확인):**

- **백엔드/DB:** Railway(NestJS) + Railway MySQL. `migrationsRun:true`로 배포 시 스키마 자동 반영. `/health`(`app.controller.ts:38-42`)를 Railway health check에 연결.
- **앱 환경 분리:** `--dart-define=API_BASE_URL=...`(운영), 미지정 시 release는 Railway URL 폴백·debug는 로컬 분기(`api_client.dart:37-54`). 광고는 `ADS_ENABLED` env 토글(`ads_service.dart:37`). Sentry는 `SENTRY_DSN` 유무로 on/off + `kReleaseMode`로 environment 태깅(`main.dart:117-129`).
- **코드푸시:** Shorebird(`shorebird.yaml` 존재) — Dart-only 변경은 patch 즉시 배포, 네이티브/의존성 변경만 스토어 릴리스.
- **외부:** Firebase(FCM, `Firebase.initializeApp` in `main.dart:108`), AdMob(실 광고 ID), Resend(백엔드 OTP 이메일), Discord(백엔드 5xx·문의 웹훅).

**To-Be 추가:**

- **오브젝트 스토리지(R2/S3):** presigned URL 업로드로 이미지 base64 인라인 대체(§3.4, ADR-004). CDN 캐싱.
- **인프라 표준 결정(ADR-008):** Railway 유지 vs Fly.io+PlanetScale 이관. 메모리의 Fly.io/PlanetScale 계획은 **미실현** — 현행 Railway가 동작 중이므로 "이관 이득이 명확할 때만" 이동 권장(원칙 1).

**배포 파이프라인(To-Be):**

```mermaid
graph LR
  PR["PR 생성"] --> CI["GitHub Actions<br/>app: analyze+test / api: build+jest+migration 왕복"]
  CI -->|통과| MERGE["main 머지"]
  MERGE --> DEPLOY["Railway 자동 배포 (migrationsRun)"]
  MERGE --> TAG["태그 push"]
  TAG --> BUILD["앱 빌드 아티팩트"]
  BUILD --> DECIDE{네이티브/의존성 변경?}
  DECIDE -->|No| SB["Shorebird patch"]
  DECIDE -->|Yes| STORE["Play/App Store 릴리스"]
```

---

## 6. 횡단 관심사

- **로깅/관측.** 앱은 Sentry 연동(`main.dart:117-129`). **백엔드 Sentry 신설**(현재 없음) + 구조화 로깅(현행 `console.log` 30여 곳 → Nest `Logger`/pino로 통일) + 요청 트레이싱(request-id). Discord 5xx 알림(`all-exceptions.filter.ts`)은 유지. 결제·구독 전환 퍼널 이벤트 계측(기획 §5 요청)은 애널리틱스(Firebase Analytics/Amplitude) 별도.
- **테스트 아키텍처(피라미드 최소선).**

```mermaid
graph TB
  E2E["E2E (소수)<br/>앱: integration_test 핵심 플로우 / API: supertest happy path"]
  INT["통합 (중간)<br/>Repository↔DataSource, Gateway 재연결, 구독 게이팅"]
  UNIT["유닛 (다수)<br/>BowlingScorer(견고, 존재) · Notifier · 서비스 규칙"]
  E2E --> INT --> UNIT
```
  - 유닛: `bowling_scorer_test`·`game_series_test` 견고(유지). 신규 계산·Notifier는 유닛 우선.
  - 위젯/통합: 로그인·프레임 입력 저장·클럽 가입 핵심 플로우(현재 `widget_test.dart` 스텁만).
  - API e2e: 인증→클럽 생성→게임 저장 happy path(현재 e2e 전무). 회귀 우선순위: 소켓 재연결 복원, 드래프트 재시도, 구독 게이팅, **결제 검증**.
- **CI/CD.** 양 레포 `.github/workflows` 신설(현재 없음). PR 게이트: 앱 `flutter analyze`(선결: `analysis_options.yaml`에 `exclude:[build/**]` — 현재 미설정으로 phantom error 73건) + `flutter test`; API `nest build` + `jest` + 마이그레이션 up/down 왕복.
- **보안.** JWT(전역 가드)·3단계 RBAC·전역 Throttler는 이미 견고. 갚을 곳: 전역 ValidationPipe(P6), CORS 화이트리스트, 결제 서버 검증(원칙 8), 시크릿 ConfigModule 일원화 + 부팅 검증. 이미지 presigned URL은 만료·경로 스코프로 무단 업로드 차단.
- **성능.** 오늘 상태 부재로 화면 재진입 중복 호출(P1) → Riverpod `keepAlive`/캐시로 해소. 이미지 CDN화(base64 제거)로 페이로드·DB row 축소. 소켓은 DB 왕복이 잦으므로(핸들러마다 `getRoomState`) 확장 시 방 상태 캐시 검토.
- **접근성/i18n 확장 지점.** 국내 우선이라 후순위지만 **구조만 선제 확보:** 문자열은 신규 UI부터 `l10n` arb로 추출 가능하게 하드코딩 격리, 위젯은 `Semantics` 라벨·폰트 배율 대응을 신규 UI 규약에 편입(전면 소급 금지).

---

## 7. 마이그레이션 전략 (점진적 스트랭글러)

**핵심 순서: `analyze 위생 → CI/CD → go_router → { 타입안전, Riverpod 부분도입 } → 딥링크·웹`.** 각 단계는 앞 단계의 안전망(CI) 위에서 진행하고, 새 구조는 **파일럿 feature 1개(권장: game 또는 group의 단일 화면)**에서 검증 후 확대한다. 전면 리팩터는 하지 않는다(원칙 1·2).

```mermaid
graph LR
  A["analyze 위생<br/>exclude build/**"] --> B["CI/CD 최소선"]
  B --> C["go_router 전환<br/>(선행 리팩터)"]
  C --> D["typed 모델<br/>(신규 우선)"]
  C --> E["딥링크"]
  B --> F["이미지 presigned<br/>(독립)"]
  B --> G["백엔드 ValidationPipe<br/>(독립)"]
  D --> H["Riverpod 파일럿→확대"]
  C --> I["웹/관리자"]
  H --> J["결제 파이프라인"]
```

| 단계 | 작업 | 규모 | 리스크 | 롤백 | 검증 | 로드맵 매핑 |
|------|------|:----:|--------|------|------|------|
| 0 | `analysis_options.yaml` `exclude:[build/**]` | S | 매우낮음 | 되돌리기 1줄 | analyze 0건 유지 | Now |
| 0 | 백엔드 전역 ValidationPipe + class-validator | S | 중(기존 DTO 전수 점검) | 파이프 제거 | e2e happy path, 400 응답 확인 | Now |
| 0 | CI/CD 최소선(analyze+test / build+jest) | M | 낮음 | 워크플로 비활성 | PR에서 게이트 동작 | Now |
| 0 | 이미지 base64→presigned(R2) + 이관 스크립트 | M | 중(기존 base64 데이터 이관) | 컬럼 유지·듀얼리드 | 업/다운로드 e2e, 기존 아바타 표시 | Now(독립) |
| 1 | **go_router 전환**(ShellRoute + redirect 가드) | L | 중(전 화면 네비 경로 변경) | feature 플래그로 구 Navigator 병존 | 전 라우트 스모크, 딥링크 스텁 | Next(선행) |
| 1 | typed 모델(freezed+json_serializable, 신규 우선) | M | 낮음(점진) | DTO 단위 되돌림 | 파싱 유닛테스트 | Next |
| 1 | 클럽 모집/정원/공개·비공개(capacity/visibility 스키마) | M | 중(신규 마이그레이션) | down 마이그레이션 | 정원 초과 가입 차단 e2e | Next |
| 2 | Riverpod 파일럿 1화면 → 신규 feature 확대 | L | 중(회귀) | 화면 단위 구 setState 병존 | 파일럿 화면 위젯테스트 | Later(이득 확인 후) |
| 2 | 딥링크(초대→설치→가입) | L | 중(도메인 검증 파일) | 링크 비활성 | 콜드/웜 설치 후 가입 | Later |
| 2 | 결제 파이프라인(Play Billing + 서버 검증 + RTDN) | L | 높음(매출·정합성) | 상품 비활성·수동 부여 폴백 | 검증/RTDN e2e, 환불 시나리오 | Later(기획 결정 후) |
| 2 | 웹/관리자, iOS 정식 출시, i18n, 접근성 | L/M | 낮음~중 | 개별 | 각 | Later |

**전환 안전 규칙:**

- **파일럿-우선.** go_router는 전면 전환이 불가피(라우팅은 전역)하므로, feature 플래그로 구 Navigator 경로를 한 릴리스간 병존시켜 롤백 여지를 남긴다. Riverpod·typed 모델은 화면/DTO 단위로 병존 가능해 롤백이 값싸다.
- **CI 없으면 리팩터 없음.** 단계 1 이후 모든 구조 변경은 CI 게이트 통과가 조건.
- **결제는 맨 뒤.** 매출·정합성 리스크가 커 typed 모델·상태관리·관측(퍼널 계측)이 자리잡은 뒤 착수. 착수 전까지는 현행 문의-유도 폴백 유지.

---

## 8. ADR (아키텍처 결정 기록)

### ADR-001 — 상태관리: Riverpod
- **Context.** StatefulWidget+로컬 state로 화면 재진입 중복 호출·페이지 간 수동 동기화(P1). 1인 유지보수.
- **Decision.** Riverpod 3.x(code-gen)를 목표 상태로 채택, **부분·점진 도입**(파일럿→신규 우선).
- **Alternatives.** Bloc(보일러플레이트 과다), Provider(레거시·타입안전 약함), 현행 유지(확장 시 병목).
- **Consequences.** (+) `AsyncValue` 3상태·내장 DI·화면단위 도입·테스트 override. (−) 러닝커브·code-gen 빌드 단계. 로드맵의 "보류" 입장과는 "목표는 채택, 전환은 점진"으로 정합.

### ADR-002 — 라우팅: go_router
- **Context.** `Navigator.push` 52곳, 딥링크/푸시/웹 진입점 부재(P2). 초대코드 딥링크가 P3 핵심.
- **Decision.** go_router + `StatefulShellRoute`(MainContainer 탭 보존) + `redirect` 인증 가드. **가장 먼저** 착수하는 선행 리팩터.
- **Alternatives.** auto_route(code-gen 무거움), Navigator 2.0 직접(보일러플레이트), 현행 유지(딥링크 불가).
- **Consequences.** (+) 딥링크·푸시·웹 URL 공통 기반, 인증 리다이렉트 중앙화. (−) 전 화면 네비 경로 일괄 변경(전면성) → feature 플래그 병존으로 완화.

### ADR-003 — 타입 생성: freezed + json_serializable
- **Context.** `Map<String,dynamic>` 178곳·수기 fromJson 26개, 필드 오타가 런타임 에러(P3).
- **Decision.** DTO는 json_serializable(서버 스키마 1:1), 도메인 모델은 freezed(불변·union), 매핑은 `toDomain()`에 격리. 신규부터 적용.
- **Alternatives.** built_value(장황), 수기 유지(취약), dart_mappable(생태계 작음).
- **Consequences.** (+) 컴파일 타임 안전·copyWith·패턴매칭. (−) code-gen. 점진 적용이라 저위험.

### ADR-004 — 이미지 스토리지: base64 → 오브젝트 스토리지(R2/S3) presigned
- **Context.** 이미지가 base64 Data URI로 `LONGTEXT`에 인라인(P5) → DB 비대·CDN 부재·미디어 확장 불가.
- **Decision.** R2(우선; S3 호환·이그레스 무료) presigned PUT 업로드, DB엔 URL만(`VARCHAR`). 앱은 리사이즈 후 PUT. 기존 base64는 이관 스크립트 + 듀얼리드로 전환.
- **Alternatives.** base64 유지(부채 누적), 서버 multer 프록시 업로드(서버 대역폭·부하), Firebase Storage(생태계 락인).
- **Consequences.** (+) DB 경량·CDN·사진 피드 확장 여지. (−) 스토리지 계정·presigned 발급 엔드포인트·이관 비용. 독립 실행 가능(Now).

### ADR-005 — 결제: Play Billing + 서버 영수증 검증 + RTDN
- **Context.** 결제 서버 코드 전무(P7), 구독이 30일 체험 게이트뿐. 매출 광고 의존.
- **Decision.** 앱 `in_app_purchase`(Play Billing) → 서버 `/billing/verify`가 Play Developer API로 재검증 → 기존 `subscription_status`에 기록(게이팅 재사용) → RTDN(Pub/Sub)로 갱신·해지·환불 동기화. 서버 권위(클라 토큰 불신).
- **Alternatives.** 클라 신뢰(위조 위험·금지), RevenueCat(월비용·락인이나 초기 속도 이점 — 규모 커지면 재검토), 웹 PG(스토어 정책 위반 소지).
- **Consequences.** (+) 자동 구독 매출·정합성·환불 처리. (−) Play Console/서비스계정·RTDN 인프라·환불 엣지케이스. 리스크 높아 마이그레이션 맨 뒤. 과금 주체(개인 vs 클럽)는 기획 결정(§9)이나 스키마는 양쪽 수용.

### ADR-006 — 모듈 경계 규칙: feature 격리, core만 공유
- **Context.** feature 증가 시 상호 참조로 결합도 상승 위험.
- **Decision.** feature 간 직접 import 금지, 공유는 `core/`로 승격 또는 공개 배럴만 참조. Domain은 프레임워크 무지. 백엔드도 결제를 `billing` 모듈로 분리해 groups 비대화 억제.
- **Alternatives.** 레이어-first 분할(도메인 응집 약화), 자유 참조(결합도 폭증).
- **Consequences.** (+) 독립 진화·테스트 격리. (−) 승격 판단·배럴 관리 오버헤드. lint로 자동 강제(선택).

### ADR-007 — 백엔드 입력 검증: 전역 ValidationPipe + class-validator
- **Context.** 전역 검증 부재(`main.ts:32` TODO), class-validator 미설치 → 임의 페이로드 수신(P6).
- **Decision.** class-validator/transformer 추가 → 전 DTO 데코레이터 정리 → `useGlobalPipes(ValidationPipe{whitelist,forbidNonWhitelisted,transform})`. 소켓 핸들러도 대칭 검증.
- **Alternatives.** 서비스 레이어 개별 방어 유지(누락 위험), zod 파이프(생태계 상이).
- **Consequences.** (+) 신뢰 경계 봉인·자동 400. (−) 기존 DTO 전수 점검. 규모 S, Now.

### ADR-008 — 인프라 표준: 현행 Railway 유지 (Fly.io/PlanetScale 이관 보류)
- **Context.** 메모리·로드맵은 Fly.io+PlanetScale 계획이나 **실제 운영은 Railway**(`api_client.dart:41-42`, MYSQL* env). 이관은 미실현.
- **Decision.** 이관 이득(비용·성능·리전)이 정량적으로 확인되기 전까지 **Railway 유지**. `migrationsRun` 자동 배포·`/health` 연계·시크릿 일원화로 현행을 다진다.
- **Alternatives.** 즉시 Fly.io+PlanetScale 이관(전환 비용·리스크, 현시점 이득 불명확), 멀티클라우드(과설계).
- **Consequences.** (+) 전환 리스크 회피·집중. (−) 계획 문서와 현실 불일치 → 본 ADR로 명시 정정. 수평 확장 필요 시 Redis 어댑터(§4.4) 먼저 검토.

---

## 9. 리스크 & 열린 질문

**아키텍처 리스크:**

| 리스크 | 성격 | 완화 |
|--------|------|------|
| go_router 전면 전환 중 회귀 | 라우팅은 전역이라 부분 전환이 어려움 | feature 플래그 병존 + 전 라우트 스모크 테스트 + CI 선행 |
| Riverpod 도입이 "이득 대비 과투자"가 될 위험 | 로드맵도 "보류" 권고 | 파일럿 1화면으로 ROI 먼저 검증 후 확대(전면 금지) |
| 결제 파이프라인 정합성(환불·유예·중복 토큰) | 매출·신뢰 직결 | 서버 권위 검증 + purchase 이력 테이블(멱등) + RTDN 재조회 + e2e |
| `migrationsRun:true`가 부팅을 막을 위험 | 롤백 불가 마이그레이션 | CI up/down 왕복 게이트 + 배포 전 dry-run |
| 이미지 base64 이관 중 데이터 유실 | 기존 아바타 손상 | 듀얼리드(URL 없으면 base64 폴백) + 배치 이관 검증 |
| 인메모리 소켓 맵 소실(다중 인스턴스) | 확장 시 방 분할 | DB 권위 유지 + 확장 시점에 Redis 어댑터(그 전엔 미도입) |
| 정정 사실: 정기전 스키마 = 참가자 명시 배치(RSVP 상태 컬럼 없음) | 문서-스키마 불일치 | 기획이 진짜 RSVP(참/불참 응답)를 원하면 별도 컬럼·플로우 필요 — 현재는 배치 모델 |

**1인 개발자가 결정해야 할 트레이드오프(우선순위 순):**

1. **전환 범위: 전면 리팩터 vs 신규 feature만 신아키텍처.** 이 문서의 권고는 **후자(스트랭글러)** — 단, go_router만은 전역이라 예외적으로 전면 전환. 동의하는가?
2. **결제 과금 주체:** 개인 구독 vs 클럽장 클럽 단위. 스키마는 양쪽 수용하나 UX·매출 모델이 갈린다(기획 §3.1). 결제 착수 전 확정 필요.
3. **결제 도입 방식:** 직접 서버 검증(ADR-005) vs RevenueCat(속도↑·월비용). 초기 매출 규모가 작으면 RevenueCat로 빨리 열고 나중에 자체 검증으로 이관하는 2단계도 합리적.
4. **인프라 이관:** Railway 유지(권고) vs Fly.io+PlanetScale. 이관 트리거(비용·성능 임계)를 수치로 정의해두면 결정이 쉬워진다.
5. **상태관리 착수 시점:** 로드맵 "보류" vs 이 문서 "라우팅 후 파일럿". 소셜/피드 등 대형 기능을 언제 시작하느냐가 트리거 — 그 직전에 파일럿을 붙이는 것을 권장.
6. **이미지/미디어 확장:** 아바타로만 쓸지, 사진 피드까지 갈지. 후자면 R2 이관이 선행조건이고 모더레이션 정책이 새 리스크(기획 §3.4/§3.5).

---

### 부록 — 이 문서가 코드로 정정/확정한 사실

| 항목 | 종전 서술(문서·메모리) | 실제(2026-07-22 코드) |
|------|------------------------|------------------------|
| 운영 인프라 | Fly.io + PlanetScale(계획) | **Railway**(NestJS) + **Railway MySQL** — `api_client.dart:41-42`, `app.module.ts:48-71` |
| 백엔드 Sentry | (일부 문서 "검토") | **없음**(앱만 Sentry). 백엔드 관측은 Discord 5xx + `/health` |
| 정기전 RSVP | "정기전(RSVP)" | 참가자 **명시 배치**(lane/team/handicap), RSVP 응답 컬럼 없음 — `1798-CreateClubEvents` |
| 마이그레이션 수 | 29개 | ~28개(`InitBaseline`~`1805-AddInviteCodeToGroups`) |
| class-validator | (전역 검증 예정) | **미설치** — ValidationPipe TODO(`main.ts:32`) 확정 |
| RBAC | (3단계 RBAC) | 3단계 맞으나 **선언적 가드 아님** — 서비스 명령형 `assertOwner/assertStaffOrAbove` + env `ADMIN_USER_IDS` |
| 결제 | (프리미엄 구독) | **결제 서버 코드 전무** — 30일 체험 게이트만, `ACTIVE`는 어드민만 부여 |

> 본 문서는 `DEVELOPMENT_PLAN_2026-07.md`(개발 로드맵)·`PLANNING_REVIEW_2026-07.md`(기획)와 함께 읽는다. 개발 문서가 "무엇을 언제"를, 기획 문서가 "왜·의사결정"을, 이 문서가 "어떤 구조로·어떻게 전환"을 담당한다. 외부 인터페이스(엔드포인트·소켓 이벤트·환경변수)가 바뀌면 해당 feature/모듈의 `README.md`와 이 문서의 관련 절을 같은 PR에서 갱신한다.
