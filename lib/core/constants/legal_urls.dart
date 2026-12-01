/// 법적 문서 URL (#132).
///
/// 개인정보처리방침의 기준 문서는 app-policies 저장소(GitHub Pages) 하나다.
/// 방침 내용과 시행일은 그 문서에서만 관리하고, 앱에는 이 URL만 둔다.
/// 서버 `GET /privacy`도 같은 URL로 리다이렉트한다
/// (strike_log_api `src/legal/privacy-policy.html.ts`의 `PRIVACY_POLICY_URL`).
abstract class LegalUrls {
  static const String privacyPolicy =
      'https://dev-hojung.github.io/app-policies/strike-log/privacy/';

  /// 기기 언어가 한국어면 한국어 섹션(`#ko`)으로, 아니면 문서 처음으로 연다.
  static Uri privacyPolicyFor(String languageCode) => Uri.parse(
        languageCode == 'ko' ? '$privacyPolicy#ko' : privacyPolicy,
      );
}
