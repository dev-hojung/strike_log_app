# Strike Log

볼링 경기 기록·통계·클럽 커뮤니티 Flutter 앱.

## 개요

10프레임 볼링 점수 입력·계산·저장과 개인/시리즈/클럽 3가지 게임 모드를 제공하는 모바일 앱.
NestJS 백엔드(`/Users/khj/develop/strike_log_api`)와 JWT + Socket.IO + FCM으로 통신.

## 주요 기능

- **점수 기록**: 10프레임 입력 + 자동 스트라이크·스페어 보너스 계산
- **3가지 모드**: 개인 / 시리즈(3·6게임 묶음) / 클럽(Socket.IO 실시간 점수 공유)
- **대시보드**: 평균·최고 점수, 추이 차트, 베스트 시리즈, 이번 달 요약, 출석 streak + 최근 배지
- **클럽**: 생성·가입 승인제, 멤버 통계, 클럽 랭킹
- **배지**: 25개 카탈로그 (마일스톤/점수/스트라이크/시리즈/streak/클럽), 신규 획득 시 모달 + 푸시
- **알림**: 인앱 목록 + 미읽음 뱃지 + FCM(클럽 게임/베스트 갱신/배지)
- **결과 공유**: 게임/상세/시리즈 결과 이미지 캡처 → share_plus

## 기술 스택

| 구분 | 기술 |
|------|------|
| 프레임워크 | Flutter (Dart SDK ^3.6.0) |
| HTTP | Dio |
| 실시간 | socket_io_client |
| 차트 | fl_chart |
| 로컬 저장 | shared_preferences |
| 푸시 | firebase_messaging + flutter_local_notifications |
| 폰트 | Google Fonts (Lexend) |
| 아이콘 | Material Symbols Icons |

## 디렉터리 구조

```
lib/
├── main.dart
├── core/                       — 공통 인프라 (services/widgets/errors/theme/constants)
└── features/
    ├── auth/                   — 로그인·회원가입
    ├── game/                   — 점수 입력·저장·조회·시리즈·클럽 (핵심 도메인)
    ├── home/                   — 대시보드
    ├── group/                  — 클럽 (생성·가입·랭킹·관리)
    ├── badges/                 — 배지 + 출석 streak
    ├── notifications/          — 알림 목록 + FCM
    ├── profile/                — 프로필·계정 설정
    └── legal/                  — 개인정보처리방침·이용약관
```

각 디렉터리에는 상세 `README.md`가 있음.

## 빌드 & 실행

```bash
flutter pub get
flutter run                  # 디바이스 자동 감지
flutter analyze              # 정적 분석
flutter test                 # 테스트
```

### 환경

- `.env` 파일이 프로젝트 루트에 필요 (flutter_dotenv가 기동 시 로드)
- 백엔드 로컬 서버 포트: `3001`
  - Android 에뮬레이터: `http://10.0.2.2:3001`
  - iOS 시뮬레이터: `http://127.0.0.1:3001`
  - 자동 분기는 `lib/core/services/api_client.dart`

### Android 에뮬레이터 헬퍼
```bash
fra      # zsh 함수: 에뮬레이터 자동 부팅 + 빈 포트 탐색
```

## 아키텍처 메모

- 상태관리: **StatefulWidget + setState** (Provider/Riverpod/BLoC 없음)
- 네비게이션: 직접 `Navigator.push/pop` (네임드 라우트 X)
- 세션: `SharedPreferences`에 `user_id` + JWT 보관
- 다크 모드 기본 (`ThemeMode.dark`)
- 색상 팔레트: `core/constants/app_colors.dart` (primary `#135BEC`)

## 최소 지원 버전(강제 업데이트, #174)

- 앱 시작 시 `GET {API}/app-config/version`을 Firebase 초기화와 **동시에** 확인한다(상한 2초, 인증 헤더 없음). `lib/core/services/version_gate.dart`
- 내 빌드 번호(`pubspec.yaml`의 `+N` = Android versionCode) **< minBuild** 일 때만 `ForceUpdatePage`(닫기·뒤로 가기·광고 없음)를 띄운다. 이때 광고·ATT·FCM·세션 갱신·출석 체크를 시작하지 않는다.
- 오류·시간 초과·이상한 값 → 그냥 통과(fail-open). 값은 기기에 저장하지 않는다.
- 복귀 시: 일반 화면은 마지막 확인 후 1시간이 지났을 때만, 강제 화면은 매번 다시 확인한다.
- 업데이트 버튼: Android는 `market://details?id=com.strikelog.app` → 실패 시 웹 Play URL → 실패 시 스낵바. iOS는 `StoreUrls.appStore`(`https://apps.apple.com/app/id6782319771`)를 열고, 실패하면 스낵바. 이 값이 비어 있으면 서버 `APP_MIN_BUILD_IOS`는 0으로 유지한다.
- 문구는 기기 언어(ko면 한국어, 그 밖은 영어). `lib/features/force_update/force_update_strings.dart`
- 최소 버전 올리기·되돌리기 절차는 `strike_log_api/README.md` "최소 지원 앱 버전" 참고.
- ⚠️ 이 장치가 없는 기존 빌드(≤ 40)는 서버 값으로 막을 수 없다.

## 출시 인프라

- 호스팅: **Railway All-in-one** (백엔드 + MySQL)
- 도메인: **strikelog.xyz** (Cloudflare Registrar, API: `api.strikelog.xyz`)
- 푸시: Firebase Spark
- 에러: 앱 외부 오류 수집 없음(오류 수집 SDK 사용 안 함, 2026-12-11 결정 #349). 서버 5xx는 Discord 알림
- 플랫폼: **Android(Google Play `com.strikelog.app`) · iOS(App Store `com.strikelog.bowling`, id6782319771) 출시** — iOS는 2026-12-08 iTunes Lookup API(`https://itunes.apple.com/lookup?bundleId=com.strikelog.bowling&country=kr`)로 확인 (최초 출시 2026-06-25, 당시 1.0.5) · 저장소 최신 빌드 1.0.6+41(2026-12-15 Shorebird 릴리스, `pubspec.yaml:19`), 스토어 반영 여부는 대표 확인 필요

자세한 출시 절차는 메모리 `project_launch_plan.md` 참조.

## 라이선스 / 운영자

- 운영자: 김호정 (dev.hojung@gmail.com)
- 비공개 개인 프로젝트
