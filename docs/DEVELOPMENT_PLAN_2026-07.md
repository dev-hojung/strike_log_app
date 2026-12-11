# Strike Log — 개발 로드맵 & 기술 계획

> Sentry: 사용 안 함(2026-12-11 결정, #349). 본문의 Sentry 언급은 작성 당시 기록이다.

**작성 기준일:** 2026-07-22
**현재 버전:** v1.0.4+39
**대상 레포:**
- 앱: `/Users/khj/develop/strike_log_app` (Flutter, Dart SDK ^3.6.0)
- API: `/Users/khj/develop/strike_log_api` (NestJS + TypeORM + MySQL)

> 이 문서는 실제 코드 확인(2026-07-22)을 근거로 작성했다. 구 `docs/IMPROVEMENT_PLAN.md`(2026-04-21)와 `TODO.md`(2026-04-15)는 상당 부분 이미 구현되어 stale하다. 이 문서가 최신 기준이다.
> 규모 라벨: **S**(1~2일) / **M**(3~5일) / **L**(1주+). 의존성은 `A → B`(A가 B의 선행조건)로 표기한다.

---

## 1. 요약

코드베이스는 **출시 가능한 건전성**을 이미 확보한 상태다. 백엔드는 마이그레이션 기반 스키마 관리(`src/migrations/` 29개), 전역 rate limiting(`ThrottlerModule`), `/health` 엔드포인트, 전역 `AllExceptionsFilter`, JWT 인증, 3단계 RBAC를 갖췄고, 앱은 Sentry 연동, Dio 401 인터셉터(중복 로그아웃 가드 포함), Shorebird 코드푸시, 게임 드래프트 자동 재시도까지 운영 기능이 붙어 있다. 앱 `lib/` 소스의 `flutter analyze` 경고는 **0건**이다(73건은 모두 `build/` 하위 third-party 캐시 노이즈). 즉 과거 로드맵의 "실서비스 전 필수" 보안·운영 항목은 대부분 해소됐다.

남은 것은 **확장성을 위한 구조적 기술 부채**와 **다음 기능 세트의 선행 리팩터**다. 지금 가장 시급한 기술 과제:

1. **[L] 라우팅 구조화(`go_router` 도입) → 딥링크 기반**: 현재 `Navigator.push` 직접 호출이라 초대코드 딥링크(설치→가입)를 붙일 진입점이 없다. P3 클럽 확장의 핵심 선행조건.
2. **[M] 타입 안전성**: `lib/` 전역에 `Map<String, dynamic>` **178곳**. 모델 클래스/`json_serializable`로 API 경계를 봉인해야 기능 증가 시 런타임 필드 오류를 막는다.
3. **[M] 이미지 저장 방식 전환**: 프로필/클럽 이미지가 base64 Data URI로 `LONGTEXT`(`users.profile_image_url`) 컬럼에 인라인 저장됨(`image_upload_service.dart:toBase64DataUri`). DB 비대화·조회 성능·CDN 부재 문제. 오브젝트 스토리지(R2/S3) presigned 업로드로 전환.
4. **[M] CI/CD 부재**: 양 레포 모두 `.github/workflows/` 없음. `flutter analyze`+`flutter test`, `nest build`+`jest`를 PR 게이트로 자동화.
5. **[S] 백엔드 DTO 검증 전역화**: `main.ts:32`에 "글로벌 ValidationPipe 도입 예정" 주석만 있고 `class-validator` 전역 미적용. 입력 신뢰 경계의 마지막 구멍.

상태관리(Riverpod 등) 도입은 **지금은 보류 권장**(아래 2절 근거) — 비용 대비 이득이 아직 낮다.

---

## 2. 아키텍처 현황 & 기술 부채

| 항목 | 현재 상태 (근거) | 문제 | 권장 방향 | 규모 | 리스크 |
|------|------------------|------|-----------|:----:|--------|
| **상태관리** | `StatefulWidget` + 로컬 state. Provider/BLoC/Riverpod 미사용(`pubspec.yaml`에 없음). 세션은 SharedPreferences(`user_id`) | 페이지 간 데이터 동기화 수동, 동일 데이터 네트워크 반복 호출 | **부분 도입만.** 홈/프로필/클럽 공유 상태에 한해 경량 도입(Riverpod). 전면 리팩터 금지 | L | 전면 도입 시 회귀 위험 큼 → 이득 대비 과투자. **지금은 보류** |
| **라우팅** | `Navigator.push`/`pop` 직접, named route 없음(`CLAUDE.md` 규약). `MainContainer`가 bottom-nav 허브 | 딥링크/푸시 라우팅 진입점 없음 → P3 딥링크 불가 | `go_router` 도입, URL 스킴/App Links 매핑 | L | **선행 리팩터** — 딥링크·웹의 공통 선행조건 |
| **딥링크** | 관련 패키지 없음(`uni_links`/`app_links`/`firebase_dynamic_links` 미설치) | 초대코드 공유→앱 설치→자동 가입 흐름 불가 | `app_links` + `go_router` 조합, Android App Links/iOS Universal Links | M | `라우팅` 완료에 의존 |
| **타입 안전성** | `Map<String, dynamic>` **178곳**(`lib/` 전역). freezed/json_serializable/json_annotation 미사용 | 필드명 오타·누락이 런타임 에러로. 기능 증가 시 취약 | API 응답 모델 클래스화 + `json_serializable`. 신규 피처부터 우선 적용 | M | 점진 적용 가능(저위험) |
| **API 레이어** | `ApiClient`(Dio 싱글톤) 401 인터셉터+중복 로그아웃 가드(`api_client.dart:72-99`), 피처별 `*ApiService` 래핑 | 대체로 일관적. 일부 페이지에 Dio 호출 잔존 가능 | 현 구조 유지, 페이지 내 직접 호출만 서비스로 흡수 | S | 낮음 (기반 양호) |
| **이미지 저장** | base64 Data URI를 `LONGTEXT` 컬럼에 인라인(`image_upload_service.dart`, `profile_image_url LONGTEXT` — mig 1783). 업로드 엔드포인트/multer/S3 **없음** | DB row 비대화, 조회 성능 저하, CDN 캐싱 불가, 대역폭 낭비 | R2/S3 presigned URL 업로드, DB엔 URL만. 앱은 리사이즈 후 PUT | M | 마이그레이션 시 기존 base64 데이터 이관 필요 |
| **에러/로깅 표준화(앱)** | Sentry 연동(`sentry_flutter ^8.14.2`). SnackBar 문구 피처별 상이, 일부 silent catch 잔존(`game_draft_repository`, `profile_page`) | 에러 UX 비일관, silent catch로 원인 유실 | 공통 에러 표시 유틸 + silent catch에 Sentry 기록+Retry UI | S | 낮음 |
| **DTO 검증(API)** | 전역 `ValidationPipe` **미적용**(`main.ts:32` "도입 예정" 주석). `class-validator` 미전역 | 임의 필드 수신, 잘못된 페이로드로 서비스 파손 가능 | `class-validator` 의존 추가 → 전 DTO 데코레이터 정리 → `useGlobalPipes(new ValidationPipe({whitelist:true}))` | S | 기존 DTO 전수 점검 필요 |
| **테스트 커버리지** | 앱: `bowling_scorer_test`·`game_series_test`·`widget_test`(기본) 3개. API: spec 6개(groups/users/games/game-rooms×2/app) | 스코어링 유닛은 견고하나 위젯/통합/E2E 부재 | 핵심 플로우 위젯 테스트 + API e2e(supertest) 최소선 확보 | M | 낮음 |
| **CI/CD** | 양 레포 `.github/workflows/` **없음** | 회귀 자동 감지 불가, 릴리스 수동 | GitHub Actions: analyze+test 게이트, 태그 시 빌드 | M | 낮음, 이득 큼 |
| **analyze 위생** | 앱 `lib/` 경고 **0건**. 단 `analysis_options.yaml`에 `exclude` 없음 → `build/ios/SourcePackages/.../firebase_messaging` 테스트가 분석돼 73건 phantom error | analyze 신호가 노이즈에 묻힘, CI 게이트 방해 | `analysis_options.yaml`에 `exclude: [build/**]` 추가 | S | 매우 낮음 |
| **백엔드 소켓** | `handleDisconnect`가 grace period + `disconnected_at` set, 30초 cleanup job이 `leaveRoom` 처리(`game-rooms.gateway.ts:102-174`) | **이미 해결됨** (TODO.md #2 완료) | 유지. 재접속 복원 로직 회귀 테스트만 보강 | — | — |
| **게임 시각 저장** | `games.started_at`/`ended_at` 컬럼 존재(entity:89-97, InitBaseline mig), 클라가 전송(`game_summary_page.dart:200`, `club_game_summary_page.dart:264`) | **이미 해결됨** (TODO.md #3 완료) | 유지. 상세 화면 "플레이 시간" 표기만 선택적 추가 | S | — |
| **웹 지원** | `dart:io`/`Platform.` 사용 **5개 파일** | 웹 빌드 시 크래시(플랫폼 분기) | 조건부 import(`dart.library.io`) 또는 `kIsWeb` 가드. 관리자 대시보드부터 | L | 우선순위 낮음 |
| **i18n** | `flutter_localizations`+`intl ^0.20.2` 있으나 `l10n.yaml`/`lib/l10n`/arb **없음** → 날짜 포맷용에 그침, 문자열 하드코딩(한국어) | 국제화 불가 | `l10n.yaml`+arb 도입, 문자열 추출. 국내 우선이면 후순위 | L | 이득 낮음(국내 타깃) |
| **접근성** | 스크린리더 라벨·폰트 배율(`textScaleFactor`) 미고려, `Colors.grey` 직접 사용처 대비 미점검 | 접근성 미달, 저시력 사용성 | Semantics 라벨, 폰트 스케일 대응, 대비 점검 | M | 낮음 |

---

## 3. 기능 개발 백로그 (엔지니어링 관점)

기획 문서(`docs/design/club-features-prd.md` 등)에서 넘어오는 기능을 개발 태스크로 분해했다.

### 3.1 이미지 저장 전환 (프로필·클럽 커버)
- **앱 변경**: `image_upload_service.dart`를 presigned PUT 방식으로 교체(리사이즈 유지, base64 인코딩 제거). 업로드 후 URL만 서버 전송.
- **백엔드 변경**: presigned URL 발급 엔드포인트 신설(R2/S3), `profile_image_url`/`cover_image_url`에 URL 저장.
- **DB 마이그레이션**: 컬럼 재사용 가능(타입은 `VARCHAR`로 축소 가능). **기존 base64 데이터 이관 스크립트** 필요.
- **규모**: M
- **의존성**: 오브젝트 스토리지 계정/버킷 선행. 독립 실행 가능.

### 3.2 딥링크 (초대코드 → 설치 → 자동 가입)
- **앱 변경**: `go_router` 도입(라우팅 리팩터) → `app_links`로 `strikelog.xyz/invite/{code}` 수신 → 미로그인 시 가입 후 초대코드 자동 소비.
- **백엔드 변경**: 초대코드 가입 API는 이미 존재(`AddInviteCodeToGroups` mig 1805, 코드 가입 구현 완료). 딥링크용 웹 랜딩(설치 유도) 페이지만 추가.
- **DB 마이그레이션**: 불필요.
- **규모**: L (라우팅 리팩터 포함)
- **의존성**: `라우팅 구조화(go_router) →` 딥링크. Android App Links/iOS Universal Links 도메인 검증 파일 호스팅 필요.

### 3.3 클럽 모집/정원/공개·비공개 (P3 잔여)
- **앱 변경**: 클럽 생성·설정에 정원·공개여부 필드, 탐색(explore) 화면 필터, 정원 초과 시 가입 차단 UX.
- **백엔드 변경**: groups에 `capacity`, `visibility`(public/private/invite-only) 컬럼 + 가입 시 정원 검증.
- **DB 마이그레이션**: **필요** (`AddCapacityVisibilityToGroups`).
- **규모**: M
- **의존성**: 없음(초대코드·RBAC 기반 존재). 딥링크와 병행 가능.

### 3.4 iOS (이미 출시됨 — 유지·최적화)
- **현황**: **iOS·Android 모두 App Store/Play 출시 완료.** `ios/Runner/GoogleService-Info.plist`, 배포 타겟 15.0, ATT/SKAdNetwork, Shorebird iOS patch 스크립트 모두 존재.
- **앱 변경**: 신규 릴리스 유지보수(스크린샷·개인정보 라벨 갱신), APNs 인증키 만료 관리.
- **백엔드 변경**: 없음.
- **DB 마이그레이션**: 불필요.
- **규모**: S (출시 완료, 유지보수 중심)
- **의존성**: 없음.

### 3.5 i18n (국제화)
- **앱 변경**: `l10n.yaml`+arb 도입, 하드코딩 문자열 추출(전 피처).
- **백엔드 변경**: 알림/이메일 템플릿 다국어화(후속).
- **DB 마이그레이션**: 불필요.
- **규모**: L
- **의존성**: 없음. 국내 우선 전략상 **Later**.

### 3.6 접근성
- **앱 변경**: `Semantics` 라벨, 폰트 배율 대응, 대비 점검. 신규 UI 규약에 편입.
- **규모**: M
- **의존성**: 없음. 점진 적용.

### 3.7 웹 지원 (관리자 대시보드 우선)
- **앱 변경**: `dart:io`/`Platform` 5개 파일 조건부 분기, 반응형 레이아웃, 관리자 기능(클럽 생성 신청 관리·유저 통계)부터.
- **규모**: L
- **의존성**: `라우팅(go_router) →` 웹(URL 라우팅 공유). **Later**.

### 3.8 소규모 UX (TODO.md 잔여)
- **드래프트 자동저장 성공 배너**: 현재 SnackBar만(`main_container.dart:_retryPendingDrafts`). 홈 상단 dismissible 배너 + 실패 건 재시도 버튼. 규모 S, DB 불필요.

---

## 4. 우선순위 & 시퀀싱

기술부채와 기능개발을 함께 배치했다. **핵심 시퀀싱: 라우팅 리팩터를 먼저 해야 딥링크·웹이 쉬워진다.**

### 🟢 Now (스프린트 1~2)
선행조건이 없고 이득이 즉각적인 것들.

| 작업 | 규모 | 근거 |
|------|:----:|------|
| `analysis_options.yaml`에 `exclude: [build/**]` | S | analyze를 CI 게이트로 쓰기 위한 선결 위생 |
| 백엔드 전역 `ValidationPipe` + `class-validator` | S | 입력 신뢰 경계 마지막 구멍 (`main.ts:32`) |
| CI/CD 최소선(analyze+test / nest build+jest) | M | 이후 모든 리팩터의 안전망 |
| 이미지 저장 전환(base64 → presigned) | M | DB 비대화 지금 막을수록 이관 비용 작음 |
| 드래프트 성공 배너 UX | S | 잔여 소품, 사용자 체감 |

**시퀀스:** `analyze 위생 → CI/CD` (CI가 analyze/test에 의존). 이미지 전환은 병렬.

### 🟡 Next (스프린트 3~5)
Now의 안전망 위에서 진행하는 구조 리팩터.

| 작업 | 규모 | 의존성 |
|------|:----:|--------|
| **라우팅 구조화(`go_router`)** | L | `CI/CD →` (회귀 안전망 필요) |
| 타입 안전성(모델+json_serializable, 신규부터) | M | 없음, 점진 |
| 클럽 모집/정원/공개·비공개 | M | 없음 |
| 위젯/통합 테스트 최소선 | M | `CI/CD →` |

**시퀀스:** `라우팅(go_router) →` 딥링크·웹의 공통 선행. 이 단계에서 반드시 완료.

### 🔵 Later (백로그)
| 작업 | 규모 | 의존성 |
|------|:----:|--------|
| 딥링크(초대코드→설치→가입) | L | `라우팅 →` 딥링크 |
| iOS 유지·릴리스 최적화(이미 출시) | S | 없음 |
| 접근성 | M | 없음 |
| 상태관리 부분 도입(필요 시) | L | 이득 확인 후 |
| 웹 지원(관리자 대시보드) | L | `라우팅 →` 웹 |
| i18n | L | 국내 우선이면 보류 |

**의존성 요약:**
`analyze 위생 → CI/CD → 라우팅(go_router) → { 딥링크, 웹 }`
`오브젝트 스토리지 → 이미지 전환`(독립)
`ValidationPipe`, `클럽 모집/정원`(독립)

---

## 5. 품질·릴리스 파이프라인

### 5.1 테스트 전략 (최소선)
- **유닛(앱)**: 스코어링 로직은 이미 견고(`bowling_scorer_test`, `game_series_test`). 신규 계산 로직은 유닛 우선.
- **위젯(앱)**: 핵심 플로우(로그인, 프레임 입력 저장, 클럽 가입) 골든/상호작용 테스트. 현재 `widget_test.dart` 기본 스텁만 → 실질 커버 추가.
- **통합/E2E(API)**: `supertest`로 인증→클럽 생성→게임 저장 happy path. 현재 spec 6개(컨트롤러/서비스 단위) → e2e 계층 추가.
- **회귀 우선순위**: 소켓 재접속 복원(grace period), 드래프트 자동 재시도, 구독 게이팅.

### 5.2 릴리스 파이프라인
- **코드푸시**: Shorebird 활용(`shorebird.yaml` 존재, iOS/Android patch 스크립트). Dart-only 변경은 patch로 즉시 배포, 네이티브/의존성 변경만 스토어 릴리스.
- **릴리스 체크리스트**:
  1. `flutter analyze`(lib/ 0건 유지) + `flutter test` 통과
  2. API `nest build` + `jest` 통과
  3. 버전 범프(`pubspec.yaml`), 마이그레이션 up/down 검증
  4. Shorebird patch 가능 여부 판정(네이티브 변경 유무)
  5. Sentry 릴리스 태깅
- **자동화 목표**: 위 1~2를 GitHub Actions PR 게이트로, 태그 push 시 빌드 아티팩트 생성.

### 5.3 모니터링·헬스체크
- **Sentry**: 앱 도입됨. 백엔드도 `AllExceptionsFilter`가 5xx Discord 알림. Sentry 백엔드 연동 추가 검토.
- **헬스체크**: `/health` 존재(`app.controller.ts:39`). Fly.io health check에 연결.

---

## 6. 비기능 요구 (NFR)

| 영역 | 현재 상태 (근거) | 남은 과제 |
|------|------------------|-----------|
| **보안** | JWT 인증, 3단계 RBAC(`SplitGroupRoles` mig 1801), 전역 Throttler(`app.module.ts:44`), OTP 이메일 폭탄 방지(`email.service.ts`), 401 중복 로그아웃 가드 | 전역 `ValidationPipe`(DTO 검증) — Now 항목. HTTPS/시크릿은 배포 시 확인 |
| **성능** | Dio 싱글톤 재사용. 다만 상태관리 부재로 페이지 재진입 시 중복 네트워크 호출 | 공유 데이터 캐싱(상태관리 부분 도입과 연계), 이미지 CDN화(base64 제거) |
| **확장성** | 마이그레이션 기반 스키마, **Railway 호스팅 실운영**(`strikelogapi-production.up.railway.app`, GitHub main 푸시 시 자동배포 + `migrationsRun:true`). ※구 Fly.io+PlanetScale 계획은 미채택 | 푸시=프로덕션 DB 마이그레이션 자동적용 → additive-only·배포 전 백업. DB 커넥션 풀·인덱스 점검 |
| **관측성** | `/health`, `AllExceptionsFilter`(5xx Discord), Sentry(앱) | 구조화 로깅(현재 `console.log` 잔존), 백엔드 Sentry, 요청 트레이싱 |

---

## 7. 잔여 클린업 체크리스트

TODO.md·감사 결과 중 **아직 유효한** 자잘한 항목만 추림 (이미 해결된 것은 제외).

- [ ] `analysis_options.yaml`에 `exclude: [build/**]` 추가 → analyze phantom error 73건 제거 (앱 `lib/`는 이미 0건)
- [ ] 백엔드 전역 `ValidationPipe` 도입 (`main.ts:32` 주석 해소)
- [ ] silent catch 보강: `game_draft_repository.dart`(드래프트 손상 시 사용자 선택지), `profile_page.dart`·`account_settings_page.dart`(`catch(_){}` → Sentry+Retry)
- [ ] 드래프트 자동저장 성공 홈 배너 UX (현재 SnackBar만, `main_container.dart:_retryPendingDrafts`)
- [ ] 입력 검증 실시간 피드백: `signup_page`(비번 강도/이메일 중복), `game_room_page`(방 코드 실시간 검증), 전반 `TextInputAction.next/done`
- [ ] 로딩/에러/빈 상태 재시도 UI: `home_dashboard_page`, `my_groups_page`
- [ ] 접근성 소품: `Colors.grey` 직접 사용처 대비 점검, 폰트 스케일 대응
- [ ] `_buildParticipantScores` 미사용 코드 정리 여부 재확인(`frame_entry_page.dart` 인근) — analyze 0건이므로 이미 정리됐을 가능성, 잔존 시 삭제

### 이미 해결되어 재작업 불필요 (기록용)
- ✅ 소켓 좀비 참가자 정리 — grace period + 30초 cleanup job (`game-rooms.gateway.ts:102-174`)
- ✅ 게임 시작/종료 시각 — `started_at`/`ended_at` 컬럼 + 클라 전송 (`game_summary_page.dart:200`)
- ✅ 앱 `lib/` `avoid_print`/`BuildContext async gap` 경고 — analyze 0건
- ✅ 전역 rate limiting, `/health`, 전역 exception filter, Sentry, DB 마이그레이션, RBAC, 초대코드, 정기전(RSVP), AdMob, 클럽 구독 게이팅
