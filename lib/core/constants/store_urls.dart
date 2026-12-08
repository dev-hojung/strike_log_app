/// 스토어 링크 상수 (#174).
///
/// 강제 업데이트 화면은 이 상수만 연다. 서버 응답으로 URL을 받지 않는다(외부 링크 변조 방지).
abstract class StoreUrls {
  static const String androidPackage = 'com.strikelog.app';

  /// Play 스토어 앱으로 바로 연다.
  static final Uri playMarket =
      Uri.parse('market://details?id=$androidPackage');

  /// Play 스토어 앱이 없을 때(에뮬레이터 등) 쓰는 웹 폴백.
  static final Uri playWeb = Uri.parse(
      'https://play.google.com/store/apps/details?id=$androidPackage');

  /// iOS App Store URL (#203). iOS 출시됨 — 번들 ID `com.strikelog.bowling`,
  /// trackId 6782319771 (2026-12-08 iTunes Lookup API
  /// `https://itunes.apple.com/lookup?bundleId=com.strikelog.bowling&country=kr` 확인).
  /// 국가·앱 이름 슬러그 없이 ID만 써서 기기 지역 스토어로 열린다.
  /// 이 값이 비면 iOS 업데이트 버튼이 아무 데도 못 가므로 서버 `APP_MIN_BUILD_IOS`는 0으로 유지해야 한다.
  static const String appStore = 'https://apps.apple.com/app/id6782319771';
}
