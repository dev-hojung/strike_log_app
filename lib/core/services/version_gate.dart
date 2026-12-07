import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import 'api_client.dart';

/// 최소 지원 버전 확인 결과 (#174).
enum VersionGateStatus { allowed, blocked }

/// allowed/blocked 사유. 로그·테스트용.
enum VersionGateReason {
  /// 정상 응답을 받아 비교했다.
  checked,

  /// 네트워크 오류, 2xx가 아닌 응답.
  error,

  /// 시간 상한(2초) 초과.
  timeout,

  /// 응답 JSON·값·현재 빌드 번호가 이상하다.
  invalid,

  /// Android/iOS가 아니다.
  unsupportedPlatform,
}

class VersionGateResult {
  const VersionGateResult({
    required this.status,
    required this.reason,
    this.version,
    this.currentBuild,
    this.minBuild,
  });

  final VersionGateStatus status;
  final VersionGateReason reason;

  /// 현재 앱 버전명 (예: 1.0.5). 알 수 없으면 null.
  final String? version;

  /// 현재 빌드 번호 (예: 40). 알 수 없으면 null.
  final int? currentBuild;

  /// 서버 최소 빌드 번호. 응답이 없거나 잘못되면 null.
  final int? minBuild;

  bool get isBlocked => status == VersionGateStatus.blocked;

  static VersionGateResult allowed(VersionGateReason reason,
          {String? version, int? currentBuild, int? minBuild}) =>
      VersionGateResult(
        status: VersionGateStatus.allowed,
        reason: reason,
        version: version,
        currentBuild: currentBuild,
        minBuild: minBuild,
      );

  @override
  String toString() =>
      'VersionGateResult($status, $reason, build=$currentBuild, min=$minBuild)';
}

/// 판정 순수 함수. 차단은 `currentBuild < minBuild` 하나뿐이고 나머지는 모두 통과(fail-open).
///
/// - [buildNumber]: PackageInfo.buildNumber 원문 (예: "40")
/// - [body]: `GET /app-config/version` 응답 본문(디코드된 JSON)
/// - [platformKey]: `android` | `ios`
VersionGateResult decideVersionGate({
  required String? buildNumber,
  required Object? body,
  required String platformKey,
  String? version,
}) {
  final current = int.tryParse((buildNumber ?? '').trim());
  if (current == null || current < 0) {
    return VersionGateResult.allowed(VersionGateReason.invalid,
        version: version);
  }
  int? minBuild;
  if (body is Map) {
    final platform = body[platformKey];
    if (platform is Map) {
      final v = platform['minBuild'];
      // 정수만 인정한다. "42"(문자열), 42.0, null, 음수는 무시.
      if (v is int && v >= 0) minBuild = v;
    }
  }
  if (minBuild == null) {
    return VersionGateResult.allowed(VersionGateReason.invalid,
        version: version, currentBuild: current);
  }
  return VersionGateResult(
    status: current < minBuild
        ? VersionGateStatus.blocked
        : VersionGateStatus.allowed,
    reason: VersionGateReason.checked,
    version: version,
    currentBuild: current,
    minBuild: minBuild,
  );
}

/// 앱 버전 정보 (테스트 주입용).
class AppVersionInfo {
  const AppVersionInfo({required this.version, required this.buildNumber});
  final String version;
  final String buildNumber;
}

typedef AppVersionLoader = Future<AppVersionInfo> Function();

Future<AppVersionInfo> _loadFromPlatform() async {
  final info = await PackageInfo.fromPlatform();
  return AppVersionInfo(version: info.version, buildNumber: info.buildNumber);
}

String? _defaultPlatformKey() {
  if (kIsWeb) return null;
  if (Platform.isAndroid) return 'android';
  if (Platform.isIOS) return 'ios';
  return null;
}

/// 최소 지원 버전 확인 서비스 (#174).
///
/// - 인증 없는 별도 HTTP 클라이언트로 `GET {baseUrl}/app-config/version`을 부른다
///   (ApiClient의 토큰 갱신·강제 로그아웃 인터셉터를 거치지 않는다).
/// - 전체 상한 2초. 어떤 실패든 allowed로 끝나고 예외를 밖으로 던지지 않는다.
/// - 받은 값은 기기에 저장하지 않는다. 마지막 확인 시각만 메모리에 둔다.
class VersionGate {
  VersionGate({
    http.Client? client,
    AppVersionLoader? versionLoader,
    String? Function()? platformKey,
    String Function()? baseUrl,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 2),
    this.recheckInterval = const Duration(hours: 1),
  })  : _client = client,
        _versionLoader = versionLoader ?? _loadFromPlatform,
        _platformKey = platformKey ?? _defaultPlatformKey,
        _baseUrl = baseUrl ?? (() => ApiClient.baseUrl),
        _clock = clock ?? DateTime.now;

  static final VersionGate instance = VersionGate();

  final http.Client? _client;
  final AppVersionLoader _versionLoader;
  final String? Function() _platformKey;
  final String Function() _baseUrl;
  final DateTime Function() _clock;
  final Duration timeout;
  final Duration recheckInterval;

  DateTime? _lastCheckedAt;
  Future<VersionGateResult>? _inFlight;

  DateTime? get lastCheckedAt => _lastCheckedAt;

  /// 일반 화면에서 복귀했을 때 다시 확인할 때가 됐는지 (마지막 확인 후 1시간).
  bool shouldRecheckOnResume() {
    final last = _lastCheckedAt;
    if (last == null) return true;
    return _clock().difference(last) >= recheckInterval;
  }

  /// 확인 실행. 동시에 여러 번 불러도 요청은 1건이다.
  Future<VersionGateResult> check() {
    return _inFlight ??= _checkOnce().whenComplete(() => _inFlight = null);
  }

  Future<VersionGateResult> _checkOnce() async {
    _lastCheckedAt = _clock();
    final key = _platformKey();
    if (key == null) {
      return VersionGateResult.allowed(VersionGateReason.unsupportedPlatform);
    }
    AppVersionInfo? info;
    try {
      return await _fetchAndDecide(key, (i) => info = i).timeout(timeout);
    } on TimeoutException {
      _log('timeout');
      return VersionGateResult.allowed(VersionGateReason.timeout,
          version: info?.version,
          currentBuild: int.tryParse(info?.buildNumber ?? ''));
    } catch (e) {
      _log('error: $e');
      return VersionGateResult.allowed(VersionGateReason.error,
          version: info?.version,
          currentBuild: int.tryParse(info?.buildNumber ?? ''));
    }
  }

  Future<VersionGateResult> _fetchAndDecide(
      String key, void Function(AppVersionInfo) onInfo) async {
    final info = await _versionLoader();
    onInfo(info);
    final uri = Uri.parse('${_baseUrl()}/app-config/version');
    final client = _client ?? http.Client();
    try {
      // Authorization 헤더를 붙이지 않는다.
      final res =
          await client.get(uri, headers: const {'Accept': 'application/json'});
      if (res.statusCode < 200 || res.statusCode >= 300) {
        _log('http ${res.statusCode}');
        return VersionGateResult.allowed(VersionGateReason.error,
            version: info.version,
            currentBuild: int.tryParse(info.buildNumber));
      }
      Object? body;
      try {
        body = jsonDecode(res.body);
      } on FormatException {
        body = null;
      }
      final result = decideVersionGate(
        buildNumber: info.buildNumber,
        body: body,
        platformKey: key,
        version: info.version,
      );
      _log('$result');
      return result;
    } finally {
      if (_client == null) client.close();
    }
  }

  void _log(String msg) => debugPrint('[VersionGate] $msg');
}
