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

  /// iOS App Store URL. iOS 미출시라 비어 있다 (대표 확인 필요).
  /// 비어 있는 동안 서버 `APP_MIN_BUILD_IOS`는 0으로 유지해야 한다.
  static const String appStore = '';
}
