import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bowling/core/constants/legal_urls.dart';
import 'package:flutter_bowling/features/legal/presentation/pages/privacy_policy_page.dart';

void main() {
  const base = 'https://dev-hojung.github.io/app-policies/strike-log/privacy/';

  test('URL 상수는 기준 문서(app-policies)를 가리킨다', () {
    expect(LegalUrls.privacyPolicy, base);
    expect(LegalUrls.privacyPolicyFor('ko').toString(), '$base#ko');
    expect(LegalUrls.privacyPolicyFor('en').toString(), base);
    expect(LegalUrls.privacyPolicyFor('ja').toString(), base);
  });

  Future<void> pump(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(MaterialApp(home: page));
    await tester.pump();
  }

  testWidgets('요약이 보이고 시행일은 화면에 없다', (tester) async {
    await pump(tester, PrivacyPolicyPage(launcher: (_) async => true));
    expect(find.textContaining('이용 통계(Google Analytics for Firebase)'),
        findsOneWidget);
    expect(find.textContaining('광고 SDK 진단 정보'), findsOneWidget);
    expect(find.text('전체 방침 보기'), findsOneWidget);
    expect(find.textContaining('시행일'), findsNothing);
    expect(find.textContaining('2026-'), findsNothing);
  });

  testWidgets('한국어 기기는 #ko 앵커로 연다', (tester) async {
    final opened = <Uri>[];
    await pump(
      tester,
      PrivacyPolicyPage(
        languageCode: 'ko',
        launcher: (u) async {
          opened.add(u);
          return true;
        },
      ),
    );
    await tester.tap(find.byKey(const Key('privacyOpenFull')));
    await tester.pump();
    expect(opened.single.toString(), '$base#ko');
    expect(find.byKey(const Key('privacyUrlText')), findsNothing);
  });

  testWidgets('그 밖의 언어는 기본 URL을 연다', (tester) async {
    final opened = <Uri>[];
    await pump(
      tester,
      PrivacyPolicyPage(
        languageCode: 'en',
        launcher: (u) async {
          opened.add(u);
          return true;
        },
      ),
    );
    await tester.tap(find.byKey(const Key('privacyOpenFull')));
    await tester.pump();
    expect(opened.single.toString(), base);
  });

  for (final (label, launcher) in <(String, PrivacyUrlLauncher)>[
    ('false 반환', (Uri _) async => false),
    ('예외 발생', (Uri _) async => throw PlatformException(code: 'x')),
  ]) {
    testWidgets('브라우저를 열 수 없으면($label) URL과 복사 버튼을 보여준다',
        (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      await pump(
        tester,
        PrivacyPolicyPage(languageCode: 'ko', launcher: launcher),
      );
      await tester.tap(find.byKey(const Key('privacyOpenFull')));
      await tester.pump();

      expect(find.byKey(const Key('privacyUrlText')), findsOneWidget);
      expect(find.text('$base#ko'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('privacyCopyUrl')));
      await tester.tap(find.byKey(const Key('privacyCopyUrl')));
      await tester.pump();
      expect(copied, '$base#ko');
      expect(find.text('주소를 복사했습니다.'), findsOneWidget);
    });
  }
}
