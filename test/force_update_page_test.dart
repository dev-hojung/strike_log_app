import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter_bowling/core/constants/store_urls.dart';
import 'package:flutter_bowling/core/services/version_gate.dart';
import 'package:flutter_bowling/core/theme/app_theme.dart';
import 'package:flutter_bowling/features/force_update/force_update_page.dart';
import 'package:flutter_bowling/features/force_update/force_update_strings.dart';
import 'package:flutter_bowling/main.dart';

/// #174 강제 업데이트 화면·흐름 (PRD AC-6~10, AC-12~14).
void main() {
  Future<void> pumpPage(
    WidgetTester tester, {
    String lang = 'en',
    bool dark = true,
    StoreUrlLauncher? launcher,
    bool isIOS = false,
    String appStoreUrl = StoreUrls.appStore,
  }) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: const Scaffold(body: Text('PREV')),
    ));
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute(
      builder: (_) => ForceUpdatePage(
        version: '1.0.5',
        currentBuild: 40,
        minBuild: 41,
        languageCode: lang,
        launcher: launcher ?? (_) async => true,
        isIOS: isIOS,
        appStoreUrl: appStoreUrl,
      ),
    ));
    await tester.pumpAndSettle();
  }

  test('문구: ko로 시작하면 한국어, 나머지는 영어', () {
    expect(ForceUpdateStrings.of('ko').title, '업데이트가 필요해요');
    expect(ForceUpdateStrings.of('en').title, 'Update required');
    expect(ForceUpdateStrings.of('ja').title, 'Update required');
    expect(ForceUpdateStrings.of('en').currentVersion('1.0.5', 40),
        'Current version 1.0.5 (40)');
    expect(ForceUpdateStrings.of('ko').currentVersion('1.0.5', 40),
        '현재 버전 1.0.5 (40)');
  });

  testWidgets('EN 문구·현재 버전이 보이고 광고 위젯이 없다', (tester) async {
    await pumpPage(tester);
    expect(find.text('Update required'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);
    expect(find.text('Current version 1.0.5 (40)'), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(BackButton), findsNothing);
    expect(
        find.byWidgetPredicate(
            (w) => w.runtimeType.toString().contains('Ad')),
        findsNothing);
  });

  // AC-7
  testWidgets('시스템 뒤로 가기로 이전 화면에 돌아가지 않는다', (tester) async {
    await pumpPage(tester, lang: 'ko');
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    await nav.maybePop();
    await tester.pumpAndSettle();
    expect(find.text('업데이트가 필요해요'), findsOneWidget);
  });

  // AC-9
  testWidgets('업데이트 → market:// 먼저, 실패하면 웹 URL', (tester) async {
    final opened = <Uri>[];
    await pumpPage(tester, launcher: (u) async {
      opened.add(u);
      return u.scheme == 'https';
    });
    await tester.tap(find.byKey(const Key('forceUpdateButton')));
    await tester.pumpAndSettle();
    expect(opened, [StoreUrls.playMarket, StoreUrls.playWeb]);
    expect(opened.first.toString(),
        'market://details?id=com.strikelog.app');
    expect(find.byKey(const Key('forceUpdateStoreError')), findsNothing);
  });

  // AC-10
  testWidgets('둘 다 실패 → 스낵바, 앱 유지', (tester) async {
    await pumpPage(tester, lang: 'ko', launcher: (_) async => false);
    await tester.tap(find.byKey(const Key('forceUpdateButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('스토어를 열 수 없어요'), findsOneWidget);
    expect(find.text('업데이트가 필요해요'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('iOS: App Store URL이 비어 있으면 열기 시도 없이 스낵바', (tester) async {
    final opened = <Uri>[];
    await pumpPage(tester, isIOS: true, appStoreUrl: '', launcher: (u) async {
      opened.add(u);
      return true;
    });
    await tester.tap(find.byKey(const Key('forceUpdateButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(opened, isEmpty);
    expect(find.byKey(const Key('forceUpdateStoreError')), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  // #203 AC-2: 실제 App Store 링크(iTunes Lookup trackId 6782319771)
  test('App Store URL은 trackId 기반 https 링크', () {
    expect(StoreUrls.appStore, 'https://apps.apple.com/app/id6782319771');
    final uri = Uri.parse(StoreUrls.appStore);
    expect(uri.scheme, 'https');
    expect(uri.host, 'apps.apple.com');
  });

  // #203 AC-3
  testWidgets('iOS: App Store URL 하나만 1회 열고, 성공하면 스낵바 없음',
      (tester) async {
    final opened = <Uri>[];
    await pumpPage(tester, isIOS: true, launcher: (u) async {
      opened.add(u);
      return true;
    });
    await tester.tap(find.byKey(const Key('forceUpdateButton')));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://apps.apple.com/app/id6782319771')]);
    expect(find.byKey(const Key('forceUpdateStoreError')), findsNothing);
  });

  // #203 AC-4
  testWidgets('iOS: App Store 열기 실패 → 스낵바, S1 유지', (tester) async {
    final opened = <Uri>[];
    await pumpPage(tester, lang: 'ko', isIOS: true, launcher: (u) async {
      opened.add(u);
      return false;
    });
    await tester.tap(find.byKey(const Key('forceUpdateButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(opened, [Uri.parse(StoreUrls.appStore)]);
    expect(find.textContaining('스토어를 열 수 없어요'), findsOneWidget);
    expect(find.text('업데이트가 필요해요'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  // AC-14: 360dp × 글꼴 1.3배, EN/KO × 라이트/다크에서 오버플로 없음
  for (final lang in ['en', 'ko']) {
    for (final dark in [true, false]) {
      for (final size in [const Size(360, 640), const Size(320, 480)]) {
        testWidgets(
            'AC-14 오버플로 없음: $lang ${dark ? 'dark' : 'light'} '
            '${size.width.toInt()}x${size.height.toInt()} ×1.3', (tester) async {
          tester.view.physicalSize = size * 3;
          tester.view.devicePixelRatio = 3;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pumpPage(tester, lang: lang, dark: dark);
          expect(tester.takeException(), isNull);
          // 버튼은 스크롤해서라도 닿을 수 있어야 한다.
          await tester.scrollUntilVisible(
              find.byKey(const Key('forceUpdateButton')), 100,
              scrollable: find.byType(Scrollable).first);
          expect(find.byKey(const Key('forceUpdateButton')).hitTestable(),
              findsOneWidget);
        });
      }
    }
  }

  group('BowlingApp 연결', () {
    http.Response json(Object body) => http.Response(jsonEncode(body), 200);

    VersionGate makeGate(int Function() minBuild,
            {required void Function() onRequest,
            DateTime Function()? clock}) =>
        VersionGate(
          client: MockClient((_) async {
            onRequest();
            return json({
              'android': {'minBuild': minBuild()},
              'ios': {'minBuild': 0},
            });
          }),
          versionLoader: () async =>
              const AppVersionInfo(version: '1.0.5', buildNumber: '40'),
          platformKey: () => 'android',
          baseUrl: () => 'http://api.test',
          clock: clock,
        );

    const blocked = VersionGateResult(
      status: VersionGateStatus.blocked,
      reason: VersionGateReason.checked,
      version: '1.0.5',
      currentBuild: 40,
      minBuild: 41,
    );

    Future<void> resume(WidgetTester tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    }

    // AC-6, AC-8: 차단 시작이면 첫 화면이 S1이고 후속 서비스(1초 지연 타이머)를 시작하지 않는다.
    // 자동 로그인(initialUserId 있음)이어도 같다.
    for (final userId in [null, 'u1']) {
      testWidgets('blocked 시작 → S1, 후속 서비스 없음 (userId=$userId)',
          (tester) async {
        await tester.pumpWidget(BowlingApp(
          initialHome: const Text('HOME'),
          initialUserId: userId,
          forceUpdate: blocked,
          versionGate: makeGate(() => 41, onRequest: () {}),
        ));
        await tester.pump();
        expect(find.byType(ForceUpdatePage), findsOneWidget);
        expect(find.text('HOME'), findsNothing);
        // 타이머가 남아 있으면 테스트 프레임워크가 실패시킨다(= 광고·FCM 미시작).
      });
    }

    // AC-12
    testWidgets('S1에서 복귀 시 서버 값이 내려가 있으면 정상 첫 화면 + 서비스 시작',
        (tester) async {
      var min = 41;
      var requests = 0;
      await tester.pumpWidget(BowlingApp(
        initialHome: const Text('HOME'),
        forceUpdate: blocked,
        versionGate: makeGate(() => min, onRequest: () => requests++),
      ));
      await tester.pump();

      await resume(tester);
      expect(requests, 1, reason: 'S1 복귀는 항상 재확인');
      expect(find.byType(ForceUpdatePage), findsOneWidget);

      min = 0;
      await resume(tester);
      expect(requests, 2);
      expect(find.byType(ForceUpdatePage), findsNothing);
      expect(find.text('HOME'), findsOneWidget);
      // 미뤘던 후속 서비스의 1초 지연을 흘려보낸다(스모크 테스트와 동일).
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    });

    // AC-13
    testWidgets('정상 사용 중 1시간 미만 복귀는 요청 없음, 1시간 뒤 blocked면 S1',
        (tester) async {
      var now = DateTime(2026, 12, 7, 10);
      var min = 0;
      var requests = 0;
      final gate = makeGate(() => min,
          onRequest: () => requests++, clock: () => now);
      await tester.runAsync(() => gate.check()); // 시작 시 확인(allowed)
      expect(requests, 1);

      await tester.pumpWidget(BowlingApp(
        initialHome: const Text('HOME'),
        versionGate: gate,
      ));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      now = now.add(const Duration(minutes: 30));
      min = 41;
      await resume(tester);
      expect(requests, 1);
      expect(find.text('HOME'), findsOneWidget);

      now = now.add(const Duration(minutes: 31));
      await resume(tester);
      expect(requests, 2);
      expect(find.byType(ForceUpdatePage), findsOneWidget);
      expect(find.text('HOME'), findsNothing);

      // S1에서 다시 복귀해도 중복 push 없음
      await resume(tester);
      expect(find.byType(ForceUpdatePage), findsOneWidget);
    });
  });
}
