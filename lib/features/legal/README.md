# Legal — 약관 / 개인정보처리방침

## 목적
스토어 심사 + 「개인정보 보호법」 준수를 위한 정적 법적 페이지. 회원가입 시 필수 동의 + 프로필 진입점.

## 페이지
- `PrivacyPolicyPage` — 짧은 요약 + "전체 방침 보기"(외부 브라우저). 전문은 기준 문서(#132)
- `TermsOfServicePage` — 짧은 요약 + "전체 약관 보기"(외부 브라우저). 전문은 기준 문서(#454). 2026-05-22 시행 내장 10개 조문은 #454에서 삭제하고 웹판(13개 조항 + 부칙, EN·KO)으로 개정

## 개인정보처리방침·이용약관 기준 문서 (#132, #454)
- 방침 전문과 시행일은 app-policies 저장소의 `strike-log/privacy/` **한 곳에만** 있다.
  URL은 `lib/core/constants/legal_urls.dart`의 `LegalUrls.privacyPolicy` 하나로 관리한다.
- 서버 `GET /privacy`도 같은 URL로 리다이렉트한다(`PRIVACY_POLICY_REDIRECT=true`일 때).
- 이용약관 전문과 시행일도 app-policies `strike-log/terms/` **한 곳에만** 있다(`LegalUrls.termsOfService`, 한국어 기기는 `#ko`).
- 앱 요약에는 날짜나 기준 문서에 없는 사실을 넣지 않는다. 약관 요약(`TermsOfServicePage`)을 바꾸면 웹 약관 4~7항과 대조한다.
- 순서: 웹 약관을 먼저 게시(= 시행)한 뒤 앱 패치를 배포한다. 반대로 하면 앱이 404를 연다.
- 약관 변경 공지: 약관 2항에 따라 시행 7일 전(불리한 변경은 30일 전) 앱 안 공지 → 시행일에 웹 게시.

## 운영자 정보
- 책임자: **김호정**
- 이메일: **dev.hojung@gmail.com**
- 이용약관 시행일: 웹 기준 문서(`strike-log/terms/`)의 날짜 줄. 앱에는 두지 않는다.

> 개인 무료 앱이라 회사명·주소·사업자등록번호는 포함하지 않음. 유료/IAP 도입 시 사업자 정보 추가 필요.

## 진입점
- `SignupPage` — 필수 동의 체크박스 + 인라인 링크 (미동의 시 가입 버튼 비활성)
- `AccountSettingsPage` — "약관 및 정책" 섹션에서 항상 접근 가능

## 의존성
- `url_launcher` — 방침·약관 전문을 외부 브라우저로 연다 (`canLaunchUrl`을 쓰지 않으므로 Android `<queries>` 불필요)
