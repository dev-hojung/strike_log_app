# Legal — 약관 / 개인정보처리방침

## 목적
스토어 심사 + 「개인정보 보호법」 준수를 위한 정적 법적 페이지. 회원가입 시 필수 동의 + 프로필 진입점.

## 페이지
- `PrivacyPolicyPage` — 짧은 요약 + "전체 방침 보기"(외부 브라우저). 전문은 기준 문서(#132)
- `TermsOfServicePage` — 정의/효력/이용계약/회원 의무/운영자 면책/지적재산권/분쟁 (10개 조문 + 부칙)

## 개인정보처리방침 기준 문서 (#132)
- 방침 전문과 시행일은 app-policies 저장소의 `strike-log/privacy/` **한 곳에만** 있다.
  URL은 `lib/core/constants/legal_urls.dart`의 `LegalUrls.privacyPolicy` 하나로 관리한다.
- 서버 `GET /privacy`도 같은 URL로 리다이렉트한다(`PRIVACY_POLICY_REDIRECT=true`일 때).
- 앱 요약에는 날짜나 기준 문서에 없는 사실을 넣지 않는다.

## 운영자 정보
- 책임자: **김호정**
- 이메일: **dev.hojung@gmail.com**
- 이용약관 시행일: `TermsOfServicePage._effectiveDate` (현재 `2026-05-22`)

> 개인 무료 앱이라 회사명·주소·사업자등록번호는 포함하지 않음. 유료/IAP 도입 시 사업자 정보 추가 필요.

## 진입점
- `SignupPage` — 필수 동의 체크박스 + 인라인 링크 (미동의 시 가입 버튼 비활성)
- `AccountSettingsPage` — "약관 및 정책" 섹션에서 항상 접근 가능

## 의존성
- `url_launcher` — 방침 전문을 외부 브라우저로 연다 (`canLaunchUrl`을 쓰지 않으므로 Android `<queries>` 불필요)
