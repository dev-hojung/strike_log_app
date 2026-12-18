# Strike Log: Flutter 3.50 · AGP 9 · Gradle 9 전환 시험과 Shorebird 릴리스 호환 계획 (#479)

- 작성: 2026-12-18 개발팀 (#479). **2차 개정: 같은 날 QA FAIL 반영 (12장)**
- 기준 커밋: `2053d15` (main, 1.0.6+41)
- 시험 환경: 격리 worktree `~/develop/worktrees/strike_log_479` (브랜치 `exp/479-flutter350-agp9`, 커밋 없음)
  - 시험 SDK: `~/develop/sdks/flutter-3.50.3` (rev `493b58a7f9`, Dart 3.14.3)
  - **기준선 worktree**: `~/develop/worktrees/strike_log_479_base` (detached `2053d15`, 추적 변경 0)
  - **기준선 SDK**: `~/develop/sdks/flutter-3.41.9` (rev `00b0c91f06`, Dart 3.11.5). 1.0.6+41 릴리스와 같은 Flutter 버전 (`scripts/shorebird_release.sh:26`)
  - 공용 SDK: `/opt/homebrew/bin/flutter` 3.41.2. 끝난 뒤에도 3.41.2 그대로임
- 전환 diff: `docs/upgrade/0479-flutter350-agp9.patch` (SHA-256 `d018a6ae…abba`, main에 `git apply --check` 통과, 아직 적용 안 함). 2차 재실행 뒤 worktree에서 다시 뽑은 diff도 같은 SHA-256
- 증거 로그: `docs/qa/0479/` — 파일 색인은 `docs/qa/0479/README.md`

---

## 1. 판정: **조건부 가능**

> Android는 옵트아웃 플래그 없이(`builtInKotlin=true`, `newDsl=true`) Groovy DSL 그대로 debug APK·release APK·AAB 빌드에 성공했다. 기존 테스트 275개도 모두 통과하고, **1.0.6+41과 같은 Flutter 3.41.9 기준선**과 테스트 이름·결과가 275개 모두 같다(`test_results_b1_vs_r2.diff` 0줄). badging·권한도 3.41.9 기준선과 바이트 단위로 같다. `lib/`는 한 줄도 바꾸지 않았다.
> 다만 아래 4가지 조건 때문에 "가능"이 아니라 "조건부"로 판정한다.
> ① `google_mobile_ads` 5 → 9 메이저 상향이 **필수**다. 실기기 광고·UMP 회귀는 아직 못 했다.
> ② 에뮬레이터·iOS 실행 회귀를 못 했다. `.env`·`GoogleService-Info.plist`(비밀)가 격리 공간에 없기 때문이다.
> ③ `flutter analyze` 기본 실행이 info 67건(Material 라이브러리 지원 중단 예고) 때문에 실패한다.
> ④ Shorebird는 **새 스토어 릴리스가 필수**다. 1.0.6+41에 계속 패치하려면 유지보수 브랜치가 필요하다.

| 질문 | 답 | 근거 |
|---|---|---|
| Flutter만 3.50으로 올릴 수 있나 (AGP 8 유지) | **아니오.** 3.50.3은 Gradle 9.3.1 미만, AGP 9.1.1 미만, (KGP를 쓰면) KGP 2.4.10 미만에서 빌드를 거부한다 | `flutter-3.50.3/packages/flutter_tools/gradle/src/main/kotlin/DependencyVersionChecker.kt:88-105`, 로그 `f2_apk_release.log` |
| Groovy → kts 전환이 필요한가 | **아니오 (선택).** Groovy 그대로 AGP 9 + built-in Kotlin + newDsl 빌드 성공. Flutter 공식 가이드도 Groovy 절차를 제공한다 | `f5_newdsl_apk_release.log`, [Flutter 가이드](https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-app-developers) (2026-12-18 확인) |
| JVM 11 → 17 | 필요. 바꾼 뒤 빌드 성공, badging 동일 | `android/app/build.gradle` diff |
| `kotlin-android` 제거 + `compilerOptions` | 완료. 옵트아웃 플래그 2개를 `true`로 바꿈 | 3장 F4·F5 |
| google_mobile_ads 5 → 9 | **필수.** 5.3.1의 `build.gradle:58` `configurations.all`이 Gradle 9에서 오류 | `f3_apk_release.log` |
| 1.0.6+41에 3.50 코드로 OTA 패치 가능? | **불가.** 패치는 릴리스의 Flutter(3.41.9)로만 빌드되고, Flutter 버전 변경과 네이티브 변경은 패치 대상이 아니다 | 5장 Q1~Q3 |

---

## 2. 최종 버전 조합

| 항목 | 기준선 (1.0.6+41) | 전환 후 (시험) | 비고 |
|---|---|---|---|
| Flutter / Dart | 3.41.9 (릴리스, `scripts/shorebird_release.sh:26`) / 3.11.5 | **3.50.3 / 3.14.3** | 3.50.0은 쓰지 말 것 (5장 주의) |
| Gradle wrapper | 8.11.1 | **9.5.0** | 3.50.3 템플릿 기본, 최소 9.3.1 |
| AGP | 8.9.1 | **9.3.1** | 3.50.3 템플릿 기본, 최소 9.1.1, AGP 10은 미지원 |
| Kotlin (KGP 선언) | 2.1.0 (`kotlin-android` 적용) | 2.4.20 (`apply false`만, 앱에는 적용 안 함) | **유지한다.** 선언은 built-in Kotlin이 쓰는 Kotlin 컴파일러 버전을 2.4.20으로 고정하는 역할만 한다. 근거와 실측은 2-1절 |
| Java (source/target/jvmTarget) | 11 | **17** | Flutter 최소 Java 17 |
| `android.builtInKotlin` / `android.newDsl` | false / false | **true / true** | 줄을 지우면 Flutter migrator가 `false`로 다시 넣음 (`lib/src/android/migrations/disable_built_in_kotlin_migration.dart:51`) → `true`로 둔다 |
| `android.enableJetifier` | true | **삭제** | AGP 9에서 deprecated(AGP 10 제거). `:app:checkJetifier` 결과 레거시 support 라이브러리 0건 |
| google-services Gradle 플러그인 | 4.4.2 | 4.4.2 (그대로) | AGP 9에서 빌드 성공 |
| google_mobile_ads | 5.3.1 | **9.3.0** | Android SDK 23.6.0 → 25.5.0, UMP 3.1.0 → 4.0.0 / iOS SDK 11.13.0 → 13.13.0, iOS UMP 3.1.0 그대로 |
| firebase_core·messaging·analytics | 4.15.2 / 16.7.1 / 12.6.1 | 그대로 | firebase_core·analytics는 AGP 9 built-in Kotlin일 때 KGP를 적용하지 않는 조건문 내장 (`firebase_core-4.15.2/android/build.gradle:21-28`) |
| minSdk / targetSdk / compileSdk / versionCode | 24 / 36 / 36 / 41 | 24 / 36 / 36 / 41 | badging 동일 |
| iOS 배포 대상 / 의존성 관리 | 15.0 / CocoaPods | 15.0 / CocoaPods | GMA 9.3.0 podspec 최소 13.0. SwiftPM은 pubspec에서 끔 |

### 2-1. `settings.gradle`의 KGP `apply false` 선언을 남기는 이유 (QA 4번)

`android/settings.gradle`에는 `id "org.jetbrains.kotlin.android" version "2.4.20" apply false`가 남아 있다. 앱 모듈은 KGP를 적용하지 않는다(`kotlin-android` 삭제). 그런데도 이 줄을 남기는 근거는 다음과 같다.

| 근거 | 내용 | 출처 |
|---|---|---|
| Flutter 3.50.3 공식 템플릿 | 새 앱 템플릿이 AGP 9 기준에서도 `id("org.jetbrains.kotlin.android") version "{{kotlinVersion}}" apply false`를 넣는다. 값은 `templateKotlinGradlePluginVersion = '2.4.20'` | `flutter-3.50.3/packages/flutter_tools/templates/app/android.tmpl/settings.gradle.kts.tmpl:23`, `lib/src/android/gradle_utils.dart:47` |
| `apply false`의 실제 효과 (실측) | 선언이 **있으면** `:app`의 `kotlin { }` 확장과 컴파일러가 `kotlin-gradle-plugin-2.4.20`에서 로드된다. **지우면** `kotlin-gradle-plugin-2.4.10`이 로드된다. 두 경우 모두 `app_has_kotlin_android_plugin=false`다 | `k0_kgp_probe.log`, `k1_kgp_probe.log` (init script `~/develop/worktrees/kgp_probe.gradle`) |
| 선언이 없을 때 2.4.10이 쓰이는 이유 | AGP 9.3.1 POM의 KGP runtime 의존성은 2.2.10이다. Flutter Gradle 플러그인이 `implementation("org.jetbrains.kotlin:kotlin-gradle-plugin:2.4.10")`을 갖고 있어서 더 높은 2.4.10이 이긴다 | `~/.gradle/caches/…/gradle-9.3.1.pom:220-225`, `flutter-3.50.3/packages/flutter_tools/gradle/build.gradle.kts:62` |
| 지워도 빌드는 되나 | 된다. 다만 결과물이 달라진다. 같은 소스인데 `classes.dex`·`classes2.dex`·`baseline.prof` CRC가 바뀐다(APK 69,542,746 B, SHA-256 `7ed403e3…1f12`) | `k1_apk_release_no_kgp_decl.log`, `k1_vs_r2_apk_entry_crc_diff.txt` |
| Flutter 버전 검사 | built-in Kotlin을 쓰면 Flutter의 KGP 최소 버전 검사(오류 2.4.10, 경고 2.4.20)는 건너뛴다. 따라서 이 선언은 검사 통과용이 아니다 | `DependencyVersionChecker.kt:103-105,137-139` |
| Android 공식 안내 | AGP 9는 KGP 2.2.10에 runtime 의존한다. 더 높은 KGP를 쓰려면 빌드 classpath에 그 버전을 직접 선언하라고 안내한다. 예시는 `buildscript { classpath }` 방식이다. settings의 `plugins { … apply false }`도 같은 classpath 고정 효과를 낸다는 것은 위 실측으로 확인했다. 공식 문서에 이 방식이 직접 적혀 있지는 않다(문서 근거는 추정) | [Android: Migrate to built-in Kotlin](https://developer.android.com/build/migrate-to-built-in-kotlin), [AGP 9.0 release notes](https://developer.android.com/build/releases/past-releases/agp-9-0-0-release-notes) (2026-12-18 확인) |

- **결론: 유지.** Flutter 템플릿과 같게 두면 다음 Flutter 업그레이드 때 migrator·템플릿과 충돌할 일이 적다. 또 Kotlin 컴파일러 버전이 Flutter Gradle 플러그인 내부 의존성(2.4.10)에 끌려가지 않고 명시값(2.4.20)으로 고정된다.
- 지우는 방식(Android 문서의 "top-level에서도 KGP 선언 제거")도 빌드는 된다. 하지만 컴파일러가 2.4.10으로 바뀌어 dex가 달라지므로, 이번 판정 범위에서는 택하지 않는다.
- 다음 Flutter 템플릿이 이 줄을 빼면 그때 따라 뺀다.

### 변경 파일 (owned paths 안, patch에 포함)

| 파일 | 변경 |
|---|---|
| `android/settings.gradle` | AGP 8.9.1 → 9.3.1, KGP 2.1.0 → 2.4.20 |
| `android/gradle/wrapper/gradle-wrapper.properties` | 8.11.1 → 9.5.0 |
| `android/app/build.gradle` | `id "kotlin-android"` 삭제, `kotlinOptions` 삭제, Java 11 → 17, 최상위 `kotlin { compilerOptions { jvmTarget = JVM_17 } }` 추가 |
| `android/gradle.properties` | `builtInKotlin`·`newDsl` → true, Jetifier 줄 삭제 |
| `pubspec.yaml` | `google_mobile_ads ^9.3.0`, `material_symbols_icons ^4.2960.0`, `share_plus ^13.3.1`, `flutter_image_compress ^2.5.1`, `flutter: config: enable-swift-package-manager: false` |
| `pubspec.lock` | 위 패키지와 Android 플러그인 3개(아래 4장) + SDK가 고정하는 test 의존성. `sdks: flutter ">=3.44.0"`로 바뀜 |
| `ios/Podfile.lock` | Google-Mobile-Ads-SDK 11.13.0 → 13.13.0, google_mobile_ads 5.3.1 → 9.3.0, Mantle 제거 |
| `test/widget_test.dart`, `test/force_update_page_test.dart` | 3.50에서 생긴 테스트 실패 2건 대응 (3장 F2) |

`lib/`는 바꾸지 않았다. `version: 1.0.6+41`도 그대로다.

---

## 3. 단계별 시험 결과

빌드는 모두 서명 키가 없는 격리 worktree에서 했다. release는 debug 서명으로 폴백된다(`android/app/build.gradle:58-60`).
`.env`는 비밀 파일이라 worktree에 없다. 그래서 **빌드 확인 동안만** `pubspec.yaml`의 `- .env` 에셋 줄을 빼고 빌드했다. patch에는 이 줄이 원래대로 남아 있다.

| 단계 | 바꾼 것 | 결과 | 시간 | 첫 오류 원문 / 비고 |
|---|---|---|---|---|
| B0 (참고) | 공용 SDK 3.41.2, 원래 구성 | ✅ release APK 68,009,981 B | 194s | SHA-256 `86ca8a7d…2596`. 1차 임시 기준선. **2차에서 B1(3.41.9)으로 대체** |
| **B1 기준선** | **Flutter 3.41.9**(릴리스와 같음), 원래 구성, 별도 worktree | ✅ | — | `pub get` 후 `pubspec.lock` 변경 0 (`b1_pub_get.log`) |
| B1 analyze | | ✅ `No issues found!` | 17s | `b1_analyze.log` |
| B1 test | | ✅ `00:12 +275: All tests passed!` | 21s | `b1_test.log`, 이름·결과 `b1_test_results.tsv` |
| B1 debug APK | | ✅ 187,333,812 B | 106s | SHA-256 `5bb01425…7c7e` |
| B1 release APK | | ✅ 68,011,629 B | 150s | SHA-256 `b2569780…d384` (debug 서명 폴백) |
| B1 AAB | | ✅ 54,647,642 B | 17s | SHA-256 `6b93cf03…9afe` |
| B1 iOS `--no-codesign` | | ❌ (비밀 파일) | 97s | `Build input file cannot be found: '…/ios/Runner/GoogleService-Info.plist'` — **기준선에서도 같은 오류**. 전환 때문이 아님 |
| B1 iOS Pods | `xcodebuild -target Pods-Runner -sdk iphoneos CODE_SIGNING_ALLOWED=NO` | ✅ `** BUILD SUCCEEDED **` | 66s | GMA SDK 11.13.0 기준. `b1_ios_pods_build.log` |
| F2 | Flutter만 3.50.3 | ❌ Gradle 단계 | 41s | `Error: Your project's Gradle version (8.11.1) is lower than Flutter's minimum supported version of 9.3.1.` |
| F2 (Dart) | `flutter test` | ❌ 컴파일 | — | `material_symbols_icons-4.2906.0/lib/src/icon_data.dart:7:32: Error: The class 'IconData' can't be extended outside of its library because it's a final class.` → **4.2960.0으로 해결**(수정판은 4.2928.0, changelog "IconData is now final"). 앱 코드는 고칠 것 없음 |
| F2 (테스트) | 위 수정 후 | ❌ 2건 → ✅ | — | `An animation is still running even after the widget tree was disposed.` (`RelayoutWhenSystemFontsChangeMixin._scheduleSystemFontsUpdate`). google_fonts 번들 폰트 로드 뒤 fontsChange 프레임 콜백이 남음 → 두 테스트 끝에 `runAsync(GoogleFonts.pendingFonts)` + `pump()` 추가 |
| F3 | Gradle 9.5.0 + AGP 9.3.1 + KGP 2.4.20, 플래그 false 유지 | ❌ | 31s | `google_mobile_ads-5.3.1/android/build.gradle line: 58` `Could not get unknown property 'all' for configuration container` → **GMA 9.3.0 상향 필수** |
| F3b | + GMA 9.3.0 | ✅ 68,846,379 B | 407s | `flutter analyze`에 새 오류 0건(GMA Dart API 호환). 경고: 앱과 플러그인 7개가 KGP를 적용함 |
| F4 | `kotlin-android` 제거, `compilerOptions`, Java 17, `builtInKotlin=true` | ❌ | 9s | `flutter_image_compress_common-1.0.6/android/build.gradle line: 24` `The 'org.jetbrains.kotlin.android' plugin is no longer required for Kotlin support since AGP 9.0.` |
| F4b | 전체 `pub upgrade` | ❌ (방식 폐기) | 53s | dio 5.11.1의 새 enum 값 때문에 `game_save_service.dart:132`, `api_error_classifier.dart:45` 컴파일 오류 → lock을 되돌리고 **필요한 패키지만** 올리는 방식으로 바꿈 |
| F4c | KGP 플러그인만 선별 상향 (4장) | ✅ 69,542,822 B | 171s | |
| F5 | `newDsl=true` | ✅ 같은 크기 | 102s | APK 해시가 F4c와 **완전히 같음** (`9ab32dbd…1255`) |
| F6 | Groovy 유지 판정 | ✅ 선택 | — | kts 전환은 하지 않음 |
| 최종 | Jetifier 삭제 | ✅ APK 69,542,822 B / AAB 70,418,739 B | 173s / 36s | APK 해시 `9ab32dbd…1255` (F4c·F5와 같음), AAB `0721effc…10d0` |
| 최종 test | Flutter 3.50.3 | ✅ `00:12 +275: All tests passed!` | — | 광고 테스트 3개 파일 39개 통과 |
| 최종 analyze | | ⚠️ info 67건, warning·error 0 | — | 4장 참고. `--no-fatal-infos`면 통과 |
| debug APK | | ⚠️ 미완 | — | 디스크 부족(`No space left on device`)으로 실패. 다른 작업과 디스크를 같이 써서 여유가 117MB까지 떨어짐. 구성 문제 아님 |
| iOS | SwiftPM 기본 | ❌ (환경) | 8s | `sandbox-exec: sandbox_apply: Operation not permitted` → 이 실행 환경의 제약. 프로젝트 문제 아님 |
| iOS | SwiftPM 끔, CocoaPods | ❌ → 해결 | 5s | `Podfile.lock`의 `Google-Mobile-Ads-SDK (= 11.13.0)`가 GMA 9.3.0 요구(`~> 13.13`)와 충돌 → `pod update Google-Mobile-Ads-SDK GoogleUserMessagingPlatform` |
| iOS 앱 빌드 | | ⛔ 대표 확인 필요 | 26s | `Build input file cannot be found: 'ios/Runner/GoogleService-Info.plist'` (git에 없는 비밀 파일, 복사하지 않음) |
| iOS Pods 빌드 | `xcodebuild -target Pods-Runner -sdk iphoneos CODE_SIGNING_ALLOWED=NO` | ✅ `** BUILD SUCCEEDED **` | 62s | google_mobile_ads 9.3.0, Google-Mobile-Ads-SDK 13.13.0, UMP 3.1.0, Firebase 12.19 등 Pod 타깃 전체 컴파일 (Xcode 27.2, CocoaPods 1.16.2) |
| **R2 재실행 (2차)** | 최종 구성 그대로, 3.50.3 | | | 아래는 QA 재현용으로 머리말(명령·SDK·시각·종료코드·시간)을 붙여 다시 돌린 결과 |
| R2 analyze | | ⚠️ info 67, warning·error 0 | 9s | 기본 실행 종료코드 1(`r2_analyze.log`), `--no-fatal-infos` 종료코드 0 |
| R2 test | | ✅ `00:16 +275: All tests passed!` | 24s | `r2_test_results.tsv` = `b1_test_results.tsv` (diff 0줄) |
| R2 debug APK | | ✅ 194,898,575 B | 56s | SHA-256 `a5184e52…0120`. 1차 디스크 부족 실패 해소 |
| R2 release APK | | ✅ 69,542,822 B | 137s | SHA-256 `3978b0b2…17e1`. 바로 다시 빌드해도 같은 해시(`r2_apk_release_repeat.log`) |
| R2 AAB | | ✅ 70,418,739 B | 21s | SHA-256 `0721effc…10d0` — **1차 최종 AAB와 같음** |
| R2 iOS `--no-codesign` | | ❌ (비밀 파일) | 47s | B1과 같은 `GoogleService-Info.plist` 오류 |
| R2 iOS Pods | | ✅ `** BUILD SUCCEEDED **` | 64s | `r2_ios_pods_build.log` |
| K1 (KGP 선언 시험) | `settings.gradle`에서 KGP 선언 삭제 | ✅ 69,542,746 B | 277s | 빌드는 되지만 Kotlin 2.4.10으로 바뀌어 dex가 달라짐 → 선언 유지 (2-1절). 시험 후 원복 |

- **기준선 메모 (2차)**: 1차는 디스크 여유 부족으로 공용 3.41.2를 기준선(B0)으로 썼다. 2차에서 1.0.6+41 릴리스와 같은 **3.41.9를 별도 경로에 받아 B1 기준선을 새로 만들었다.** 3.41.9로 `pub get`하면 main의 `pubspec.lock`이 바뀌지 않는다. 즉 main lock은 3.41.9 기준이고, B0에서 본 matcher·test_api 하향은 3.41.2에서만 생기는 차이였다.
- **iOS 앱(Runner) 빌드**: 기준선과 전환 모두 `GoogleService-Info.plist`가 없어서 같은 곳에서 멈춘다. 이 오류는 전환 때문이 아니라 격리 환경에 비밀 파일이 없어서 생긴다. Pods 타깃(광고 SDK·Firebase 등 네이티브 의존성 전체)은 양쪽 모두 빌드에 성공한다. Runner 빌드 확인은 **대표 작업 대기**다.
- **크기 (B1 기준)**:
  - release APK: 68,011,629 → 69,542,822 B (**+2.25%**). `libapp.so`가 ABI마다 +0.33MB, `classes.dex`가 +0.35MB, `libdartjni.so`가 새로 들어와 약 +0.13MB 늘었다.
  - AAB: 54,647,642 → 70,418,739 B (**+28.9%, ±5% 초과**). 원인은 `BUNDLE-METADATA/com.android.tools.build.debugsymbols/*/libapp.so.sym`(Dart 심볼, ABI 3개 합계 약 13.8MB)가 새로 포함된 것이다.
    - 압축 기준으로 메타데이터는 22.3MB → 37.1MB, 기기에 실제로 내려가는 `base/`는 32.17MB → 33.15MB(**+3.06%**)다 (`aab_size_breakdown.txt`).
    - `BUNDLE-METADATA`는 Play Console 심볼 해석용이라 사용자 다운로드 크기에는 들어가지 않는다(추정, Play 문서로 확인 안 함). 업로드 한도(AAB 압축 기준 200MB 수준)에는 여유가 있다(추정).
- **badging·권한**: 패키지 `com.strikelog.app`, versionCode 41, versionName 1.0.6, minSdk 24, targetSdk 36, compileSdk 36. `b1_badging.txt`와 `r2_badging.txt`, `b1_permissions.txt`와 `r2_permissions.txt`가 바이트 단위로 같다(SHA-256 `7b26ea86…`, `aff525e6…`).
- **재현성**:
  - 1차에서는 F4c·F5·최종 release APK 해시가 `9ab32dbd…`로 같았다. 즉 `newDsl=true`와 Jetifier 삭제는 결과물에 영향이 없다.
  - 2차 R2 release APK는 크기가 같은데(69,542,822 B) 해시가 `3978b0b2…`로 다르다. 1차 APK 파일이 남아 있지 않아 어느 항목이 달라졌는지는 비교하지 못했다. 같은 조건으로 2번 연속 빌드한 것은 해시가 같았다.
  - AAB는 1차와 2차 해시가 같다. 그래서 APK 차이는 소스·구성 차이가 아니라 빌드 시점의 APK 패키징·서명 차이로 본다(추정).

---

## 4. 플러그인 호환표

판정은 Dart 제약이 아니라 실제 Android 빌드(Gradle 9.5 + AGP 9.3.1 + `builtInKotlin=true`)와 iOS Pods 빌드로 했다.

| 플러그인 | 기준선(lock) | 시험 버전 | AGP 9 · built-in Kotlin 대응 근거 | Android | iOS(Pods) | 상향 이유 |
|---|---|---|---|---|---|---|
| google_mobile_ads | 5.3.1 | **9.3.0** (메이저) | 7.0.0 "Updated to use Gradle plugin 9.2.1". 9.3.0은 KGP 없음 | ✅ | ✅ | **필수**: 5.x는 Gradle 9에서 configure 실패 |
| material_symbols_icons | 4.2906.0 | 4.2960.0 | 4.2928.0 "IconData is now final" 대응 | ✅ | — | **필수**: Flutter 3.44+ Dart 컴파일 오류 |
| flutter_image_compress(_common) | 2.4.0 (1.0.6) | 2.5.1 (1.1.1) | common 1.1.1 `build.gradle:27-39` 조건부 KGP | ✅ | ✅ | **필수**: 1.0.6이 F4에서 실패 |
| share_plus | 13.1.0 | 13.3.1 | `build.gradle.kts:30-39` 조건부 KGP | ✅ | ✅ | 필요: 13.1.0은 F3에서 KGP 적용 경고 대상 |
| shared_preferences_android | 2.4.21 | 2.5.5 | 2.4.21은 KGP를 무조건 적용(스캔). 2.5.5는 KGP 없음 | ✅ | — | 필요 (추정: 2.4.21은 F4처럼 실패. 빌드로 따로 재현하지는 않음) |
| url_launcher_android | 6.3.30 | 6.3.35 | 위와 같음 | ✅ | — | 위와 같음 |
| webview_flutter_android (GMA 전이 의존) | 4.12.0 | 4.14.1 | 위와 같음 | ✅ | — | 위와 같음 |
| firebase_core / analytics / messaging | 4.15.2 / 12.6.1 / 16.7.1 | 그대로 | core·analytics 조건부 KGP, messaging KGP 없음 | ✅ | ✅ | 안 올림 (Firebase 3종 같은 세대 유지) |
| flutter_local_notifications | 21.0.0 | 그대로 | KGP 없음 | ✅ | ✅ | 안 올림 |
| package_info_plus | 10.2.2 | 그대로 | `build.gradle.kts:29-39` 조건부 KGP | ✅ | ✅ | 안 올림 |
| flutter_secure_storage / image_picker / path_provider / url_launcher | pubspec 기준 | 그대로 | KGP 없음 | ✅ | ✅ | 안 올림 |
| app_tracking_transparency | 2.0.7 | 그대로 | iOS 전용 | — | ✅ | 안 올림 |

- `shared_preferences_android 2.5.5`, `url_launcher_android 6.3.35`, `webview_flutter_android 4.14.1`은 `flutter: ">=3.44.0"`을 요구한다. 그래서 전환 후 `pubspec.lock`의 `sdks`가 `flutter: ">=3.44.0"`이 된다. **이 lock으로는 Flutter 3.41.9에서 `pub get` 자체가 안 된다.** 1.0.6+41 패치를 main에서 만들 수 없는 직접 근거다(5장).
- Flutter 빌드는 firebase_analytics, firebase_core, flutter_image_compress_common에 대해 "KGP 적용" 경고를 계속 낸다. 소스에 `apply plugin: 'kotlin-android'` 문자열이 있어서 나오는 정적 경고다. 이 플러그인들은 `builtInKotlin=true`에서는 조건문 때문에 KGP를 적용하지 않고, 실제 빌드도 성공했다. Flutter가 KGP 지원을 완전히 없애기 전에 각 플러그인 최신판을 다시 확인한다.

### flutter analyze info 67건
- 65건: `'package:flutter/material.dart' is deprecated … Use package:material_ui/material_ui.dart instead. This feature was deprecated after v3.47.0-0.0.pre.`
- 2건: `GlobalMaterialLocalizations`, `GlobalCupertinoLocalizations` deprecated
- 기능 오류는 아니다. Flutter 3.50은 기본 Material·Cupertino를 별도 패키지(`material_ui`·`cupertino_ui`)로 옮기는 중이다. 회사 기준 "`flutter analyze` 통과"를 지키려면 아래 둘 중 하나를 골라야 한다. **대표 확인 필요**
  1. `analysis_options.yaml`에 `deprecated_member_use: ignore`를 임시로 넣는다. 이 파일은 owned paths 밖이다.
  2. `material_ui`로 이전한다. `lib/` 65개 파일이 대상이고 별도 업무로 한다.
- Flutter 3.50.3 도구는 `analyze`뿐 아니라 **`pub get`·`test`·`build`를 실행해도** `analysis_options.yaml`에 `analyzer: exclude: [build/**, android/**, ios/**, …]`를 자동으로 추가한다(`r2_autogen_analysis_options.diff`).
- `pub get`은 `linux/flutter/generated_plugins.cmake`, `windows/flutter/generated_plugin_registrant.cc`, `windows/flutter/generated_plugins.cmake`도 다시 만든다. 추가되는 것은 `jni` FFI 플러그인과 share_plus 등록 순서이고, 자동 생성 파일이다(`r2_autogen_desktop.diff`).
- 이 파일들은 owned paths 밖이라 **시험할 때마다 `git checkout`으로 원복**했다. 지금 worktree에는 남아 있지 않다(`env_and_shorebird_evidence.txt` 7번). patch에도 넣지 않았다. main에 채택할 때는 첫 `pub get`에서 다시 생기므로 함께 커밋할 범위(대표 승인)를 정해야 한다(9장).

---

## 5. google_mobile_ads 5.3.1 → 9.3.0 영향 (#320·#321)

출처: [pub.dev google_mobile_ads changelog](https://pub.dev/packages/google_mobile_ads/changelog) (2026-12-18 확인)

| 버전 | 주요 변경 (요약) | 이 앱 영향 |
|---|---|---|
| 6.0.0 | 최소 Flutter 3.27 / Dart 3.6, AdMessageCodec deprecated API 수정, `isMounted` 추가, Android SDK 24.1.0, iOS 12.2.0, UMP Android 3.2.0 | 없음 |
| 7.0.0 | AGP 9.2.1 사용, Android SDK 24.9.0, iOS 12.14.0, **Android UMP 4.0.0** | Gradle 9 호환은 여기서부터. UMP 메이저 변경 → UMP 회귀 필요 |
| 8.0.0 | 최소 Flutter 3.38.1 / Dart 3.10, **SwiftPM 지원**, UISceneDelegate, anchored adaptive banner API 일부 deprecated | `AdSize.banner`만 써서 deprecated 대상 아님 |
| 9.0.0 | AppStateNotifier 수정, Android SDK 25.3.0, iOS 13.3.0 | 없음 |
| 9.1.0 | Ad Preloading API, `setConsentSyncId`, null-safe 반환값 | analyze 경고 0건 → 반환형 변경 영향 없음 |
| 9.2.0 | UMP 동의 화면에 registrar viewController 사용(UIScene) | iOS 동의 화면 표시 경로 바뀜 → iOS UMP 회귀 필요 |
| 9.3.0 | Next-Gen SDK 관련, Android SDK 25.5.0, iOS 13.13.0 | 없음 (Next-Gen 미사용) |

- **앱 코드의 API 사용 지점** (모두 변경 없이 컴파일됨, analyze 오류·경고 0):
  - `lib/core/services/ads_service.dart:136` `MobileAds.instance.initialize()`
  - `ads_service.dart:149-152` `requestConsentInfoUpdate(ConsentRequestParameters())`, `ConsentForm.loadAndShowConsentFormIfRequired`
  - `ads_service.dart:163,187` `canRequestAds()`, `:173-175` `getPrivacyOptionsRequirementStatus() == PrivacyOptionsRequirementStatus.required`, `:183` `ConsentForm.showPrivacyOptionsForm`
  - `ads_service.dart:214-216` `InterstitialAd.load(request: const AdRequest())`, `:326-327` `FullScreenContentCallback(onAdImpression: …)`
  - `lib/core/widgets/ad_banner_slot.dart:48-52` `BannerAd(size: AdSize.banner, listener: BannerAdListener(...))`, `:114` `AdWidget`
- **최소 OS**: Android 플러그인 minSdk 24(`google_mobile_ads-9.3.0/android/build.gradle:47`)는 앱 minSdk 24와 같아서 변화 없다. iOS podspec 최소 13.0이고 앱은 15.0이라 변화 없다.
- **광고 형식·배치·빈도·placement·reason**: `lib/`를 바꾸지 않았으므로 그대로다. 첫 세션 제외와 180초 간격(`ads_service.dart:22-23`), placement `main_tab·game_save·preload`(`ad_analytics_bridge.dart`), #320에서 없앤 내기방 광고 미복원도 코드상 그대로다.
- **계측 동일성(#321)**: `test/ad_analytics_bridge_test.dart`·`ad_policy_test.dart`·`bet_save_ad_sequence_test.dart` 39개가 3.41.2(기준선)와 3.50.3+GMA 9.3.0(전환) 양쪽에서 모두 통과한다. 이벤트 이름·파라미터는 앱 코드 상수라 SDK 상향과 무관하다. **실기기 이벤트 비교(광고 진단 화면)는 아직 하지 않았다** → 7장.

---

## 6. Shorebird 호환 (공식 문서 확인, 명령 실행 없음)

확인일은 모두 **2026-12-18**이다. Shorebird CLI 명령은 하나도 실행하지 않았다. 로컬 `~/.shorebird/bin/cache/flutter/` 폴더는 **읽기만** 했다.

| Q | 질문 | 답 | 근거 |
|---|---|---|---|
| Q1 | 패치는 릴리스와 같은 Flutter로만 빌드되나 | **예.** "Only the release command supports the `--flutter-version` option. Patches will always be built with the version of Flutter used by the release." | https://docs.shorebird.dev/getting-started/flutter-version.md ("Use a different Flutter version"), https://docs.shorebird.dev/code-push/release.md ("Choose the Flutter version") |
| Q2 | 3.50 코드를 1.0.6+41(3.41.9)에 패치할 수 있나 | **불가.** "you cannot change the Flutter version of your app using Code Push". 실측으로도 전환 lock은 `flutter >=3.44.0`이라 3.41.9에서 `pub get`부터 실패한다 | https://docs.shorebird.dev/code-push.md ("What types of changes can be included in a patch?"), 4장 lock 근거 |
| Q3 | 네이티브 변경이 있으면 | 패치에 넣을 수 없다. "Use 'shorebird release' … when modifying native platform code (… Gradle/Xcode configs …) … or updating the Flutter SDK version." `shorebird patch`는 "Your app contains native changes"로 멈춘다. 로컬에서는 `Continue anyway?`, CI에서는 중단. `--allow-native-diffs`로 강행하면 기기는 릴리스의 네이티브 코드를 그대로 쓴다. GMA 9 Dart 코드가 GMA 5 네이티브와 맞지 않아 크래시 위험이 있으므로 **쓰면 안 됨** | https://docs.shorebird.dev/llms.txt ("Releases vs. Patches"), https://docs.shorebird.dev/code-push/troubleshooting.md ("Your app contains native changes" 경고, "When to use --allow-native-diffs") |
| Q4 | Shorebird가 3.50.x를 지원하나 | **예.** 3.50.0(CLI 1.6.144), 3.50.1(1.6.146), 3.50.2(1.6.155), **3.50.3(1.6.157, 현재 기본값)**. 지정 방법은 같다(`--flutter-version=3.50.3`). CLI 1.6.155부터 `shorebird.yaml`에 `flutter_version` 고정도 가능 | https://docs.shorebird.dev/changelog.md ("Flutter 3.50.3 support" 등), flutter-version.md |
| Q5 | Shorebird 빌드가 AGP 9 / Gradle 9 / built-in Kotlin을 지원하나 | **예 (강한 근거, 직접 빌드 확인은 아님).** Shorebird의 3.50.1 포크(로컬 캐시 `f869ab46…/packages/flutter_tools/gradle/src/main/kotlin/DependencyVersionChecker.kt:90,99`)도 Gradle 9.3.1 미만, AGP 9.1.1 미만을 오류로 막는다. 즉 **3.50 기반 Shorebird 릴리스는 AGP 9·Gradle 9로만 만들 수 있다.** Shorebird가 3.50.x 지원을 공식 발표했으므로 AGP 9 빌드를 지원한다고 본다. 문서에 AGP 9 전용 제약은 없다 | 로컬 캐시(읽기 전용), changelog 1.6.157 "Android releases on Flutter 3.50.x …" |
| Q6 | Flutter 버전이 다른 릴리스 여러 개에 각각 패치할 수 있나 | **예.** "If your app has more than one release, it asks which one to patch." "A patch builds with its release's exact build, so a patch of a release built with another version … still installs that build first." CLI 1.6.157: "patching several Flutter versions in one run no longer mixes build state." 단, **패치할 소스는 그 릴리스 시점 코드(3.41.9에서 컴파일되는 코드)여야 한다** | getting-started.md, flutter-version.md, changelog 1.6.157 |

**추가로 확인한 주의 사항**
- **3.50.0 금지**: "3.50.0 left them out" — Android에서 `.env`처럼 `.`으로 시작하는 에셋이 빠진다. Strike Log는 `.env`를 에셋으로 넣으므로(`pubspec.yaml` assets) 반드시 3.50.1 이상, 권장은 3.50.3을 쓴다 (changelog "Flutter 3.50.1 support").
- **CLI 버전**: 로컬 Shorebird 캐시에는 3.41.9(`cac82be5…`, 1.0.6+41 릴리스용)와 3.50.1(`f869ab46…`)만 있다. 로컬 CLI는 1.6.146~1.6.154로 추정한다. 3.50.3 릴리스에는 CLI 1.6.157 이상이 필요하다 → 릴리스 전에 `shorebird upgrade`를 해야 한다 (**대표 작업**).
- **iOS obfuscate 크래시**: Flutter 3.47.9 `6f0092351b` 미만에서 `--obfuscate`/`--split-debug-info`로 만든 iOS 릴리스는 패치 설치 후 크래시할 수 있다(flutter-version.md "Flutter version notes" 2026-11-13). 현재 스크립트는 이 옵션을 쓰지 않으므로 1.0.6+41은 해당 없음(`scripts/shorebird_release.sh:37,44`). 3.50.3으로 바꾸면 이 문제와 무관하다.
- **3.50.2 이상의 이점**: Android·iOS 릴리스를 3.50.2 이상으로 만들면 Flutter 에셋(이미지, JSON, 기존 폰트 갱신)도 패치로 낼 수 있다 (code-push.md). 단 `.env` 같은 에셋 변경도 패치 범위에 들어오므로 운영 규칙이 필요하다.
- **사내 문서 갱신 필요**: `docs/shorebird-code-push.md:9-16`의 "에셋 추가/변경은 새 릴리스 필요"는 3.50.2 이상 릴리스부터는 틀린 설명이 된다.

---

## 7. 회귀 시험 상태 (AC-8)

| ID | 항목 | 상태 | 이유 / 필요한 것 |
|---|---|---|---|
| — | 단위·위젯 테스트 275개 | ✅ 양쪽 통과, 이름·결과 동일 | 기준선 **3.41.9**(B1), 전환 3.50.3(R2). 광고 정책·계측 테스트(`ad_analytics_bridge_test`·`ad_policy_test`·`bet_save_ad_sequence_test`) 포함 |
| — | badging·권한·크기 | ✅ badging·권한 동일, APK +2.25%, AAB 기기 전달분 +3.06% | 3장 (AAB 전체 +28.9%는 심볼 메타데이터) |
| R1~R9 | 에뮬레이터·iOS 시뮬레이터 실행 | ⛔ **미실시, 대표 확인 필요** | ① `.env`(비밀)가 격리 공간에 없어 `ADS_ENABLED`가 꺼진다(`ads_service.dart:96-97`). 그러면 광고 SDK 초기화·UMP를 확인할 수 없다 ② release 빌드는 dart-define이 없으면 운영 API로 폴백한다(`lib/core/services/api_client.dart:58-64`) → 개발 직책은 운영 서버 접속 금지 ③ iOS 앱 빌드에는 `GoogleService-Info.plist`(비밀)가 필요하다 |

- 회귀를 하려면 다음 중 하나가 필요하다: 대표가 worktree에 `.env`·`GoogleService-Info.plist`를 직접 넣어 주거나, 대표 PC에서 patch를 적용한 브랜치로 **profile/debug 빌드(테스트 광고 ID 강제, `ads_service.dart:47-48`)** + 개발 API(`--dart-define=API_BASE_URL=…`)로 R1~R9를 수행한다.
- 실행할 시나리오는 명세 AC-8의 R1~R9와 같다. 광고 진단 화면(`ad_diagnostics_page.dart`)에서 배너 로드, 전면 preload, 첫 세션 skip, cooldown skip, 표시 후 닫기 이벤트를 기준선(1.0.6+41)과 비교한다.

---

## 8. Shorebird 전환 순서 (확정안)

명세 5장 초안을 6장 근거로 확정했다. 굵게 표시한 것은 바뀐 점이다.

| 단계 | 내용 | 담당 |
|---|---|---|
| S0 | 지금: 1.0.6+41(Shorebird Flutter 3.41.9)은 그대로 패치 운영. main은 3.41 기준 유지 | 현행 |
| S1 | #479 격리 시험 → 판정 "조건부 가능" (이 문서) | 완료 |
| S2 | **유지보수 브랜치 `release/1.0.6`을 `2053d15`(또는 릴리스 빌드 커밋 `86534e7`)에서 만든다.** 전환 lock이 3.41.9에서 해석되지 않으므로, main을 전환한 뒤 1.0.6+41 패치는 이 브랜치에서만 만들 수 있다 | 대표 결정 (브랜치 생성은 controlled executor) |
| S3 | 7장 회귀 R1~R9 (profile + 테스트 광고 + 개발 API). 통과하면 판정을 "가능"으로 올림 | 대표 환경 필요 |
| S4 | patch 적용 → main. 버전 **1.1.0+42**(제안). `scripts/shorebird_release.sh:26` `FLUTTER_VERSION="3.50.3"` 또는 `shorebird.yaml`에 `flutter_version: 3.50.3` 고정(CLI 1.6.155 이상). `analysis_options.yaml` 결정(4장) 반영 | 개발(후속, 대표 승인 후) |
| S5 | `shorebird upgrade`(1.6.157 이상) → `shorebird release android/ios --flutter-version=3.50.3` → 스토어 업로드·심사 | **대표 작업** |
| S6 | 병행 기간: 1.1.0 사용자는 3.50.3 패치(main에서), 1.0.6 사용자는 긴급 수정만 `release/1.0.6`에서 패치(Shorebird가 3.41.9로 자동 빌드). **같은 수정을 두 브랜치에 각각 반영해야 한다** | 대표 실행 |
| S7 | 1.0.6 사용자가 충분히 줄면 구버전 패치 중단. 필요하면 강제 업데이트(`features/force_update`) 기준 빌드를 42로 올림 | 대표 결정 |

- **S4·S5 시점 권장**: 다른 네이티브 변경(SDK·광고·Firebase 업데이트, Play 정책 대응)이 필요해서 어차피 스토어 릴리스를 낼 때 묶는다. 다만 Flutter는 KGP 지원을 "future versions"에서 없앤다고 예고했다. 또 공용 SDK를 3.44 이상으로 올리는 순간 main(3.41 구성)이 깨진다(material_symbols_icons). 그러니 **공용 SDK 상향 전에** S4를 끝내야 한다.
- **공용 SDK 주의**: 공용 Flutter를 3.50으로 올리면 Strike Log main은 S4 전까지 빌드되지 않는다(F2 결과). 앱별로 Flutter 버전을 고정하는 방법(fvm 또는 `shorebird.yaml` pin)을 회사 표준으로 정할지 **대표 확인 필요**.

---

## 9. owned paths 밖에서 바꿔야 할 것 (이번에는 바꾸지 않음)

| 파일 | 바꿀 내용 | 시점 |
|---|---|---|
| `scripts/shorebird_release.sh:22-26` | `FLUTTER_VERSION="3.50.3"`, 주석 갱신(material_symbols_icons 문제는 4.2960.0으로 해소됨) | S4 |
| `scripts/shorebird_patch.sh:26` | 주석 "3.41.9"를 "릴리스별 Flutter(1.0.6=3.41.9, 1.1.0=3.50.3)"로 수정 | S4 |
| `shorebird.yaml` | (선택) `flutter_version: 3.50.3` 추가. CLI 1.6.155 이상 필요. 넣으면 스크립트의 `--flutter-version`과 중복되므로 한쪽만 쓴다 | S4 |
| `analysis_options.yaml` | Flutter 3.50 도구가 자동으로 넣는 `analyzer.exclude` 블록 + (선택) `deprecated_member_use` 처리 | S4 |
| `linux/flutter/generated_plugins.cmake`, `windows/flutter/generated_plugin_registrant.cc`, `windows/flutter/generated_plugins.cmake` | 전환 lock으로 `pub get`하면 자동 재생성됨(`jni` 추가, 등록 순서 변경). 데스크톱 빌드는 하지 않으므로 앱 동작에는 영향이 없다 | S4 |
| `docs/shorebird-code-push.md` (owned 안) | 릴리스별 Flutter 버전 표, 유지보수 브랜치 운영법, 3.50.2 이상 에셋 패치 설명 | S4 (이번에는 판정 문서만 작성) |

---

## 10. 남은 경고와 해소 조건

| 경고 | 출처 | 해소 조건 |
|---|---|---|
| "plugins that apply KGP: firebase_analytics, firebase_core, flutter_image_compress_common" | Flutter 정적 검사 | 실제로는 조건부라 적용하지 않음. 각 플러그인이 KGP 코드를 지운 판이 나오면 올린다 |
| Groovy `propName value` 문법 deprecated (Gradle 10 제거 예정) | 플러그인 build.gradle 다수 | 플러그인 몫. 앱의 `signingConfigs.release`(`storeFile file(...)` 등, `android/app/build.gradle:46-49`)도 같은 문법이다. `key.properties`가 있을 때만 실행돼서 이번에는 경고가 나오지 않았다. Gradle 10 전에 `storeFile = file(...)` 형식으로 바꾼다(서명 빌드라 대표 환경에서 확인 필요) |
| `package:flutter/material.dart` deprecated (info 65) | Flutter 3.47+ | `material_ui` 이전(별도 업무) |
| SwiftPM 비활성 경고 | Flutter 3.44+ | SwiftPM 전환은 별도 결정. GMA 8.0.0부터 SwiftPM 지원 |

---

## 11. 대표 확인 필요

- [ ] 판정 "조건부 가능"을 받아들일지, 그리고 회귀 R1~R9 수행 방법(대표 PC에서 profile + 개발 API, 또는 worktree에 비밀 파일 제공)
- [ ] 유지보수 브랜치 `release/1.0.6`을 둘지, 구버전 패치를 언제 중단할지, 강제 업데이트 기준을 언제 올릴지
- [ ] main 전환 시점과 버전(1.1.0+42 제안), 공용 Flutter SDK 상향 순서(S4보다 먼저 올리면 Strike Log main 빌드가 깨짐)
- [ ] `shorebird upgrade`(1.6.157 이상) → 새 릴리스 → 스토어 제출 (대표 작업)
- [ ] `flutter analyze` info 67건 처리 방법(`analysis_options.yaml` 임시 무시 vs `material_ui` 이전)
- [ ] 앱별 Flutter 버전 고정(fvm / `shorebird.yaml`)을 회사 표준으로 할지
- [ ] 격리 worktree·브랜치·시험 SDK 정리 시점. QA 재현이 끝난 뒤 `git worktree remove` 하면 된다. 대상은 아래와 같다.
  - `~/develop/worktrees/strike_log_479` (브랜치 `exp/479-flutter350-agp9`)
  - `~/develop/worktrees/strike_log_479_base` (detached)
  - `~/develop/sdks/flutter-3.50.3` (2.1GB), `~/develop/sdks/flutter-3.41.9`
  - `~/develop/worktrees/479_artifacts/` (APK·AAB·원문 로그 약 270MB)
  - 디스크 여유가 4~9GB 수준이라 빨리 정리하는 편이 좋다
  - **3.41.9 SDK는 S2 유지보수 브랜치 빌드에 다시 쓸 수 있다**

---

## 12. QA FAIL(1차) 반영 내역 (2026-12-18 2차)

| QA 요청 | 처리 | 증거 |
|---|---|---|
| 1. Flutter 3.41.9 기준선 재작성 (debug APK·release APK·AAB·iOS) | 완료. 별도 SDK `~/develop/sdks/flutter-3.41.9`와 별도 worktree를 썼다. Android 3종은 성공(해시·크기·시간 기록). iOS Runner는 기준선에서도 `GoogleService-Info.plist`가 없어 실패했고 첫 오류 원문을 남겼다. 대신 Pods 타깃 빌드는 성공 | `b1_*`, 3장 B1 행 |
| 2. 단계별 원본 로그 | 1차 로그(`f2_*`~`f5_*`, `final_*`)는 `docs/qa/0479/`에 그대로 있다. 2차 재실행 로그(`r2_*`)는 머리말·종료코드·시간을 붙여 새로 만들었다. 테스트 275개 전체 로그와 JSON 결과, iOS Pods 원문 SHA-256도 남겼다 | `docs/qa/0479/README.md` 색인 |
| 3. `analysis_options.yaml` 원복 | 완료. 원인은 Flutter 3.50.3 도구가 모든 명령에서 이 파일을 자동 수정하는 것이었다. 같은 이유로 생기는 `linux/`·`windows/` 자동 생성 파일도 원복했다. 각 자동 변경 내용은 diff로 보관 | `r2_autogen_*.diff`, `env_and_shorebird_evidence.txt` 7번 |
| 4. KGP `apply false` 근거 | 2-1절. 선언 유무를 실측했다: 2.4.20 vs 2.4.10이 로드되고 dex가 달라진다. Flutter 3.50.3 템플릿과 같게 **유지** | `k0_*`, `k1_*` |
| 5. 실기기 광고·UMP·ATT 회귀 | 대표 작업 대기(7장). 이번 업무 불합격 사유에서 제외됨(QA) | — |
| (낮음) Shorebird 미실행 독립 증거 | Shorebird CLI 로그 최신 파일은 2026-12-15 19:13이다. `~/.shorebird` 아래에서 2026-12-18 00:00 이후 바뀐 파일은 0건이다 | `env_and_shorebird_evidence.txt` 1~3번 |

- 판정은 그대로 **조건부 가능**이다. 2차에서 기준선을 3.41.9로 바꿔도 결론이 바뀌지 않았다.
  - 테스트·badging·권한이 모두 같다.
  - iOS Runner 실패는 기준선에도 있는 환경 문제다.
- 새로 알게 된 것
  - AAB 전체 크기 +28.9%. 원인은 심볼 메타데이터이고 기기 전달분은 +3.06%다.
  - Flutter 3.50.3 도구가 owned paths 밖 파일을 자동으로 수정한다.
  - 2차 release APK 해시가 1차와 다르다. AAB 해시는 같다.
