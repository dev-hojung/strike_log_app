import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter_bowling/core/services/version_gate.dart';

/// #174 최소 지원 버전 판정·장애 처리 (PRD AC-1~5, AC-13 일부).
void main() {
  group('decideVersionGate (순수 함수)', () {
    Map<String, Object?> body(Object? min) => {
          'android': {'minBuild': min},
          'ios': {'minBuild': 0},
        };

    // AC-1
    test('current 41 < min 42 → blocked', () {
      final r = decideVersionGate(
          buildNumber: '41', body: body(42), platformKey: 'android');
      expect(r.status, VersionGateStatus.blocked);
      expect(r.currentBuild, 41);
      expect(r.minBuild, 42);
    });

    // AC-2
    for (final min in [41, 0, 40]) {
      test('current 41, min $min → allowed', () {
        final r = decideVersionGate(
            buildNumber: '41', body: body(min), platformKey: 'android');
        expect(r.status, VersionGateStatus.allowed);
        expect(r.reason, VersionGateReason.checked);
      });
    }

    // AC-3 (값 이상)
    final badBodies = <String, Object?>{
      'minBuild 문자열 "42"': body('42'),
      'minBuild -1': body(-1),
      'minBuild null': body(null),
      'minBuild 42.0(double)': body(42.0),
      'android 키 없음': {
        'ios': {'minBuild': 99}
      },
      'android가 Map 아님': {'android': 42},
      '본문이 리스트': [1, 2],
      '본문 null': null,
    };
    badBodies.forEach((name, b) {
      test('$name → allowed(invalid)', () {
        final r = decideVersionGate(
            buildNumber: '41', body: b, platformKey: 'android');
        expect(r.status, VersionGateStatus.allowed);
        expect(r.reason, VersionGateReason.invalid);
      });
    });

    // AC-4
    for (final build in ['', 'abc', '1.0', null, '-3']) {
      test('buildNumber "$build" → allowed(invalid)', () {
        final r = decideVersionGate(
            buildNumber: build, body: body(9999), platformKey: 'android');
        expect(r.status, VersionGateStatus.allowed);
        expect(r.reason, VersionGateReason.invalid);
      });
    }

    test('ios 키로 판정한다', () {
      final r = decideVersionGate(
        buildNumber: '5',
        body: {
          'android': {'minBuild': 0},
          'ios': {'minBuild': 6},
        },
        platformKey: 'ios',
      );
      expect(r.isBlocked, isTrue);
    });
  });

  group('VersionGate.check (HTTP)', () {
    const info = AppVersionInfo(version: '1.0.6', buildNumber: '41');

    VersionGate gate(http.Client client,
            {Duration timeout = const Duration(seconds: 2),
            DateTime Function()? clock,
            String? platform = 'android'}) =>
        VersionGate(
          client: client,
          versionLoader: () async => info,
          platformKey: () => platform,
          baseUrl: () => 'http://api.test',
          clock: clock,
          timeout: timeout,
        );

    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status,
            headers: {'content-type': 'application/json'});

    test('blocked 응답을 받아 차단한다. URL·헤더 확인(AC-5: Authorization 없음)',
        () async {
      http.Request? sent;
      final r = await gate(MockClient((req) async {
        sent = req;
        return json({
          'android': {'minBuild': 42},
          'ios': {'minBuild': 0},
        });
      })).check();
      expect(r.isBlocked, isTrue);
      expect(r.version, '1.0.6');
      expect(sent!.url.toString(), 'http://api.test/app-config/version');
      expect(sent!.method, 'GET');
      expect(
          sent!.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('authorization')));
    });

    // AC-3 (장애)
    test('네트워크 오류 → allowed(error), 예외 없음', () async {
      final r = await gate(MockClient((_) async {
        throw http.ClientException('offline');
      })).check();
      expect(r.status, VersionGateStatus.allowed);
      expect(r.reason, VersionGateReason.error);
    });

    test('HTTP 500 → allowed(error)', () async {
      final r = await gate(MockClient((_) async => http.Response('x', 500)))
          .check();
      expect(r.status, VersionGateStatus.allowed);
      expect(r.reason, VersionGateReason.error);
    });

    test('JSON 깨짐 → allowed(invalid)', () async {
      final r = await gate(MockClient((_) async => http.Response('{oops', 200)))
          .check();
      expect(r.status, VersionGateStatus.allowed);
      expect(r.reason, VersionGateReason.invalid);
    });

    test('상한 초과(응답 지연) → allowed(timeout)', () async {
      final completer = Completer<http.Response>();
      final sw = Stopwatch()..start();
      final r = await gate(MockClient((_) => completer.future),
              timeout: const Duration(milliseconds: 50))
          .check();
      sw.stop();
      expect(r.status, VersionGateStatus.allowed);
      expect(r.reason, VersionGateReason.timeout);
      expect(r.currentBuild, 41);
      expect(sw.elapsedMilliseconds, lessThan(1000));
      completer.complete(http.Response('{}', 200));
    });

    test('기본 상한은 2초', () {
      expect(VersionGate().timeout, const Duration(seconds: 2));
      expect(VersionGate().recheckInterval, const Duration(hours: 1));
    });

    test('Android/iOS가 아니면 요청 없이 allowed', () async {
      var calls = 0;
      final r = await gate(MockClient((_) async {
        calls++;
        return json({});
      }), platform: null)
          .check();
      expect(r.reason, VersionGateReason.unsupportedPlatform);
      expect(calls, 0);
    });

    test('동시에 여러 번 불러도 요청은 1건', () async {
      var calls = 0;
      final g = gate(MockClient((_) async {
        calls++;
        return json({
          'android': {'minBuild': 0}
        });
      }));
      await Future.wait([g.check(), g.check(), g.check()]);
      expect(calls, 1);
    });

    // AC-13 (시간 판정)
    test('복귀 재확인은 마지막 확인 후 1시간이 지나야 한다', () async {
      var now = DateTime(2026, 12, 7, 10);
      final g = gate(
          MockClient((_) async => json({
                'android': {'minBuild': 0}
              })),
          clock: () => now);
      expect(g.shouldRecheckOnResume(), isTrue, reason: '한 번도 확인 안 함');
      await g.check();
      now = now.add(const Duration(minutes: 59));
      expect(g.shouldRecheckOnResume(), isFalse);
      now = now.add(const Duration(minutes: 1));
      expect(g.shouldRecheckOnResume(), isTrue);
    });
  });
}
