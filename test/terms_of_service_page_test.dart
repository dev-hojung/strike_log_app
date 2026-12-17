import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bowling/core/constants/legal_urls.dart';
import 'package:flutter_bowling/features/legal/presentation/pages/privacy_policy_page.dart';
import 'package:flutter_bowling/features/legal/presentation/pages/terms_of_service_page.dart';
import 'package:flutter_bowling/features/profile/presentation/pages/account_settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// #454: 이용약관도 기준 문서(app-policies strike-log/terms/)를 여는 요약 화면.
void main() {
  const base = 'https://dev-hojung.github.io/app-policies/strike-log/terms/';

  test('약관 URL 상수는 기준 문서(app-policies strike-log/terms/)를 가리킨다', () {
    expect(LegalUrls.termsOfService, base);
    expect(LegalUrls.termsOfServiceFor('ko').toString(), '$base#ko');
    expect(LegalUrls.termsOfServiceFor('en').toString(), base);
    expect(LegalUrls.termsOfServiceFor('ja').toString(), base);
  });

  Future<void> pump(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(MaterialApp(home: page));
    await tester.pump();
  }

  testWidgets('요약(신고 경로·광고·클럽 체험)이 보이고 시행일·내장 조문은 없다',
      (tester) async {
    await pump(tester, TermsOfServicePage(launcher: (_) async => true));
    expect(find.textContaining('프로필 > 계정 설정 > 관리자 문의'), findsOneWidget);
    expect(find.textContaining('Google AdMob 광고'), findsOneWidget);
    expect(find.textContaining('30일 무료 체험'), findsOneWidget);
    expect(find.text('전체 약관 보기'), findsOneWidget);
    expect(find.textContaining('시행일'), findsNothing);
    expect(find.textContaining('2026-'), findsNothing);
    expect(find.textContaining('제1조'), findsNothing);
    expect(find.textContaining('실명'), findsNothing);
  });

  testWidgets('한국어 기기는 #ko 앵커로 연다', (tester) async {
    final opened = <Uri>[];
    await pump(
      tester,
      TermsOfServicePage(
        languageCode: 'ko',
        launcher: (u) async {
          opened.add(u);
          return true;
        },
      ),
    );
    await tester.ensureVisible(find.byKey(const Key('termsOpenFull')));
    await tester.tap(find.byKey(const Key('termsOpenFull')));
    await tester.pump();
    expect(opened.single.toString(), '$base#ko');
    expect(find.byKey(const Key('termsUrlText')), findsNothing);
  });

  testWidgets('그 밖의 언어는 기본 URL을 연다', (tester) async {
    final opened = <Uri>[];
    await pump(
      tester,
      TermsOfServicePage(
        languageCode: 'en',
        launcher: (u) async {
          opened.add(u);
          return true;
        },
      ),
    );
    await tester.ensureVisible(find.byKey(const Key('termsOpenFull')));
    await tester.tap(find.byKey(const Key('termsOpenFull')));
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
        TermsOfServicePage(languageCode: 'ko', launcher: launcher),
      );
      await tester.ensureVisible(find.byKey(const Key('termsOpenFull')));
      await tester.tap(find.byKey(const Key('termsOpenFull')));
      await tester.pump();

      expect(find.byKey(const Key('termsUrlText')), findsOneWidget);
      expect(find.text('$base#ko'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('termsCopyUrl')));
      await tester.tap(find.byKey(const Key('termsCopyUrl')));
      await tester.pump();
      expect(copied, '$base#ko');
      expect(find.text('주소를 복사했습니다.'), findsOneWidget);
    });
  }

  testWidgets('계정 설정 > 약관 및 정책 > 이용약관을 누르면 약관 화면이 열린다',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await pump(tester, const AccountSettingsPage());
    final row = find.text('이용약관');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.byType(TermsOfServicePage), findsOneWidget);
    expect(find.byKey(const Key('termsOpenFull')), findsOneWidget);
  });
}
