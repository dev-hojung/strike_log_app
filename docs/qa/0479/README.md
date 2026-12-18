# #479 증거 목록 (docs/qa/0479)

- 1차(개발 1회차, 2026-12-18 11:40 이전): `b0_*`, `f2_*` ~ `f5_*`, `final_*`, `ios_*`, `artifact_hashes.txt`
- **2차(QA FAIL 반영, 2026-12-18 11:47~12:16)**: `b1_*`(기준선 Flutter 3.41.9), `r2_*`(전환 3.50.3 재실행), `k0_*`·`k1_*`(KGP 선언 시험), `env_and_shorebird_evidence.txt`
- 로그 머리말·꼬리말: 각 `*.log` 맨 위에 `# cmd / # cwd / # git / # flutter / # start`, 맨 아래에 `# exit_code / # elapsed_sec`가 있다. 실행기는 `~/develop/worktrees/run479.sh`이다(명령 출력 원문을 그대로 붙인다).
- 저장소 밖 원본: `~/develop/worktrees/479_artifacts/` (APK·AAB 4개, iOS Pods 빌드 원문 2개 각 약 5MB, KGP 시험 보조 로그). 저장소 안에는 발췌본과 원문 SHA-256을 남겼다.

## 시험 환경

| 구분 | 경로 | Flutter | 상태 |
|---|---|---|---|
| 기준선 | `~/develop/worktrees/strike_log_479_base` (detached `2053d15`) | `~/develop/sdks/flutter-3.41.9` (rev `00b0c91f06`, Dart 3.11.5) | 추적 변경 0 (시험 중에만 `pubspec.yaml`의 `- .env` 줄을 빼고 끝나고 원복) |
| 전환 | `~/develop/worktrees/strike_log_479` (브랜치 `exp/479-flutter350-agp9`, 커밋 없음) | `~/develop/sdks/flutter-3.50.3` (rev `493b58a7f9`, Dart 3.14.3) | patch와 같은 9개 파일만 변경 |
| 공용 | `/opt/homebrew/bin/flutter` | 3.41.2 | 바꾸지 않음 |

## 2차 로그 색인

| 파일 | 종료코드 | 초 | 내용 |
|---|---|---|---|
| `b1_pub_get.log` | 0 | 9 | 3.41.9 `pub get`. `pubspec.lock` 변경 없음 → main lock이 3.41.9로 만들어졌음을 확인 |
| `b1_analyze.log` | 0 | 17 | `No issues found!` |
| `b1_test.log` / `b1_test_json.log` | 0 / 0 | 21 / 22 | `00:12 +275: All tests passed!` |
| `b1_apk_debug.log` | 0 | 106 | debug APK 187,333,812 B |
| `b1_apk_release.log` | 0 | 150 | release APK 68,011,629 B (debug 서명 폴백) |
| `b1_aab_release.log` | 0 | 17 | AAB 54,647,642 B |
| `b1_ios_release_nocodesign.log` | **1** | 97 | `Build input file cannot be found: '…/ios/Runner/GoogleService-Info.plist'` (비밀 파일, git에 없음) |
| `b1_ios_pods_build.log` | 0 | 66 | Pods-Runner 타깃 `** BUILD SUCCEEDED **` (발췌, 원문 SHA-256 `ffe34b19…839e`) |
| `b1_artifact_hashes.txt`, `b1_badging.txt`, `b1_permissions.txt` | — | — | 해시·크기, badging, 권한 |
| `r2_pub_get.log` | 0 | 5 | 3.50.3 `pub get` |
| `r2_analyze.log` | **1** | 9 | info 67건(warning·error 0). info도 실패로 치는 기본 실행이라 종료코드 1 |
| `r2_analyze_no_fatal_infos.log` | 0 | 7 | 같은 67건, `--no-fatal-infos` |
| `r2_test.log` / `r2_test_json.log` | 0 / 0 | 24 / 13 | `00:16 +275: All tests passed!` |
| `r2_apk_debug.log` | 0 | 56 | debug APK 194,898,575 B (1차 때 디스크 부족으로 실패했던 항목) |
| `r2_apk_release.log` / `r2_apk_release_repeat.log` | 0 / 0 | 137 / 9 | release APK 69,542,822 B, 두 번 모두 SHA-256 `3978b0b2…17e1` |
| `r2_aab_release.log` | 0 | 21 | AAB 70,418,739 B, SHA-256 `0721effc…10d0` (1차와 같음) |
| `r2_ios_release_nocodesign.log` | **1** | 47 | 기준선과 같은 `GoogleService-Info.plist` 오류 |
| `r2_ios_pods_build.log` | 0 | 64 | Pods-Runner `** BUILD SUCCEEDED **` (원문 SHA-256 `c85df0ee…7e01`) |
| `r2_artifact_hashes.txt`, `r2_badging.txt`, `r2_permissions.txt` | — | — | badging·권한은 `b1_*`과 바이트 단위로 같음 |
| `r2_autogen_analysis_options.diff`, `r2_autogen_desktop.diff` | — | — | Flutter 3.50.3이 `pub get`·`test` 실행 때 owned paths 밖 파일을 자동으로 고친 내용. 시험 후 원복함 |
| `b1_test_results.tsv`, `r2_test_results.tsv`, `test_results_b1_vs_r2.diff` | — | — | 테스트 275개 이름·결과. diff 0줄(완전히 같음) |
| `aab_entry_size_compare_b1_vs_r2.txt`, `aab_size_breakdown.txt` | — | — | AAB 항목별 크기 비교 |
| `k0_kgp_probe.log` | 0 | 8 | KGP 선언 **있음** → 실제 로드 `kotlin-gradle-plugin-2.4.20` |
| `k1_settings.diff`, `k1_kgp_probe.log` | 0 | 20 | KGP 선언 **삭제** → 실제 로드 `kotlin-gradle-plugin-2.4.10` |
| `k1_apk_release_no_kgp_decl.log`, `k1_artifact_hashes.txt`, `k1_vs_r2_apk_entry_crc_diff.txt` | 0 | 277 | 선언 없이도 빌드 성공. `classes.dex`·`classes2.dex`·`baseline.prof`가 달라짐 |
| `env_and_shorebird_evidence.txt` | — | — | Shorebird 로그 최신 파일 12-15 19:13, `~/.shorebird` 12-18 이후 변경 0건, main·worktree·공용 SDK 상태 |

## 1차 로그 (그대로 둠)

`b0_*`(공용 3.41.2 기준선), `f2_apk_release.log`, `f2_test_head.log`, `f2_analyze.log`, `f3_apk_release.log`, `f3b_apk_release.log`, `f4_apk_release.log`, `f4b_apk_release.log`, `f4c_apk_release.log`, `f5_newdsl_apk_release.log`, `f5_checkJetifier.log`, `final_*`, `ios_pod_update.log`, `ios_pods_build_summary.log`, `artifact_hashes.txt`. 1차 로그는 머리말 없이 출력만 들어 있다.
