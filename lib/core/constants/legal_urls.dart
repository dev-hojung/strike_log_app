/// 법적 문서 URL (#132, 약관 #454).
///
/// 개인정보처리방침·이용약관의 기준 문서는 app-policies 저장소(GitHub Pages) 하나다.
/// 본문과 시행일은 그 문서에서만 관리하고, 앱에는 이 URL만 둔다.
/// 서버 `GET /privacy`도 같은 URL로 리다이렉트한다
/// (strike_log_api `src/legal/privacy-policy.html.ts`의 `PRIVACY_POLICY_URL`).
abstract class LegalUrls {
  static const String privacyPolicy =
      'https://dev-hojung.github.io/app-policies/strike-log/privacy/';

  /// 기기 언어가 한국어면 한국어 섹션(`#ko`)으로, 아니면 문서 처음으로 연다.
  static Uri privacyPolicyFor(String languageCode) => Uri.parse(
        languageCode == 'ko' ? '$privacyPolicy#ko' : privacyPolicy,
      );

  /// 이용약관 기준 문서 (#454). app-policies `strike-log/terms/`.
  static const String termsOfService =
      'https://dev-hojung.github.io/app-policies/strike-log/terms/';

  /// 기기 언어가 한국어면 한국어 섹션(`#ko`)으로, 아니면 문서 처음으로 연다.
  static Uri termsOfServiceFor(String languageCode) => Uri.parse(
        languageCode == 'ko' ? '$termsOfService#ko' : termsOfService,
      );
}
