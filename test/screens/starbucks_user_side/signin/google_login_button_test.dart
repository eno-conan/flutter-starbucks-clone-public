import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/constants/design_tokens.g.dart';
import 'package:testingapp/screens/starbucks_user_side/signin/widgets/google_login_button.dart';
import 'package:testingapp/services/auth_service.dart';

class _MockAuthService extends Mock implements AuthService {}

// アプリ共通テーマ（lib/app/app.dart）と同じ ElevatedButton の配色：緑の地に白い文字
final ThemeData _appLikeTheme = ThemeData(
  elevatedButtonTheme: ElevatedButtonThemeData(
    style: ElevatedButton.styleFrom(
      backgroundColor: DesignTokens.colorSemanticActionPrimary,
      foregroundColor: DesignTokens.colorSemanticActionOnPrimary,
    ),
  ),
);

void main() {
  Future<void> pumpButton(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: _appLikeTheme,
        home: Scaffold(
          body: Center(
            child: GoogleLoginButton(
              authService: _MockAuthService(),
              isLoading: false,
              email: null,
              onLoginSuccess: () async {},
              onLoadingStateChanged: (_) {},
              showSnackBar: (_) {},
            ),
          ),
        ),
      ),
    );
  }

  group('GoogleLoginButton', () {
    testWidgets('背景が白でも読めるよう、文字が白以外の色で表示されること', (tester) async {
      // Act
      await pumpButton(tester);

      // Assert: ボタン内の文字に適用される色（共通テーマの白を受け継がないこと）
      final context = tester.element(find.text('Googleログイン'));
      final textColor = DefaultTextStyle.of(context).style.color;
      expect(find.text('Googleログイン'), findsOneWidget);
      expect(textColor, DesignTokens.colorSemanticTextPrimary);
      expect(textColor, isNot(Colors.white));
    });

    testWidgets('背景は白のままであること', (tester) async {
      await pumpButton(tester);

      final button = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
      final background = button.style!.backgroundColor!.resolve(<WidgetState>{});
      expect(background, Colors.white);
    });
  });
}
