import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/screens/starbucks_user_side/signin/widgets/passkey_login_button.dart';

void main() {
  const label = 'パスキーでログイン';

  group('PasskeyLoginButton', () {
    testWidgets('金色の背景の上で、文字とアイコンが読めるコントラストで表示されること', (tester) async {
      // Arrange & Act
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(child: PasskeyLoginButton(onPressed: () {})),
          ),
        ),
      );

      // Assert: 文字は 4.5:1、アイコンは 3:1（WCAG 2.x AA の非テキスト）以上
      expect(find.text(label), findsOneWidget);
      await expectLater(
        tester,
        meetsGuideline(CustomMinimumContrastGuideline(finder: find.text(label))),
      );
      await expectLater(
        tester,
        meetsGuideline(
          CustomMinimumContrastGuideline(finder: find.byIcon(Icons.fingerprint), minimumRatio: 3.0),
        ),
      );
    });
  });
}
