/// 강제 업데이트 화면 문구 (#174). 영어 기본 + 한국어.
///
/// 앱 전체 locale은 ko로 고정이지만, 이 화면은 기기 언어로 고른다(PRD D9).
/// 앱에 ARB가 아직 없어서 키 이름만 ARB 형식(`forceUpdate*`)으로 맞춰 둔다.
/// 나중에 l10n을 도입하면 아래 값을 app_en.arb / app_ko.arb로 옮긴다.
class ForceUpdateStrings {
  const ForceUpdateStrings._(this._m);

  final Map<String, String> _m;

  static const Map<String, String> en = {
    'forceUpdateTitle': 'Update required',
    'forceUpdateBody':
        'This version of Strike Log is no longer supported. Please update to the latest version to keep recording your games.',
    'forceUpdateButton': 'Update',
    'forceUpdateCurrentVersion': 'Current version {version} ({build})',
    'forceUpdateStoreError':
        'Couldn\'t open the store. Please search for "Strike Log" on Google Play.',
  };

  static const Map<String, String> ko = {
    'forceUpdateTitle': '업데이트가 필요해요',
    'forceUpdateBody':
        '지금 사용 중인 버전은 더 이상 지원되지 않아요. 최신 버전으로 업데이트하고 계속 기록해 보세요.',
    'forceUpdateButton': '업데이트',
    'forceUpdateCurrentVersion': '현재 버전 {version} ({build})',
    'forceUpdateStoreError':
        '스토어를 열 수 없어요. Google Play에서 \'Strike Log\'를 검색해 주세요.',
  };

  /// 기기 언어 코드가 ko로 시작하면 한국어, 아니면 영어.
  factory ForceUpdateStrings.of(String languageCode) =>
      ForceUpdateStrings._(
          languageCode.toLowerCase().startsWith('ko') ? ko : en);

  String get title => _m['forceUpdateTitle']!;
  String get body => _m['forceUpdateBody']!;
  String get button => _m['forceUpdateButton']!;
  String get storeError => _m['forceUpdateStoreError']!;
  String currentVersion(String version, int build) =>
      _m['forceUpdateCurrentVersion']!
          .replaceAll('{version}', version)
          .replaceAll('{build}', '$build');
}
