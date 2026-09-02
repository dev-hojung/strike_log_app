// 앱이 기동해 MaterialApp 트리를 구성하는지 확인하는 스모크 테스트.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_bowling/main.dart';

void main() {
  testWidgets('App start test', (WidgetTester tester) async {
    await tester.pumpWidget(const BowlingApp());

    expect(find.byType(MaterialApp), findsOneWidget);

    // BowlingApp은 첫 프레임 뒤 1초 지연 후 AdMob/FCM 등 외부 서비스를
    // 초기화한다(iOS ATT 프롬프트 타이밍 회피). 테스트가 그대로 끝나면
    // 그 타이머가 pending 상태로 남아 "A Timer is still pending" 실패가
    // 발생하므로, 지연을 흘려보내 타이머를 소진시킨다.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  });
}
