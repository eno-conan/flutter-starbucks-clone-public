import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/pre_signup_user.dart';
import 'package:testingapp/provider/passkey_state_provider.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/provider/supabase_client_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/signin/login.dart';
import 'package:testingapp/screens/starbucks_user_side/signup/signup.dart';
import 'package:testingapp/screens/starbucks_user_side/signup/signup_completion.dart';
import 'package:testingapp/screens/starbucks_user_side/signup/signup_error.dart';
import 'package:testingapp/screens/starbucks_user_side/signup_pre/pre_signup.dart';
import 'package:testingapp/screens/starbucks_user_side/signup_pre/pre_signup_completion.dart';
import 'package:testingapp/services/auth_service.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

// 認証・登録の画面（ログイン、仮登録・本登録の各画面）のはみ出しを確かめる（#1400）。

class _MockAuthService extends Mock implements AuthService {}

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

/// 端末判定（プラットフォームチャネル）に触れず、パスキーを使える状態に固定する
class _FakePasskeyNotifier extends PasskeyNotifier {
  @override
  PasskeyState build() => PasskeyState(isAvailable: true, hasCheckedAvailability: true);

  @override
  Future<bool> checkAvailability() async => true;
}

void main() {
  testLayoutMatrix('ログイン画面（パスキー・Google・メールの全部入り）', (tester, size) async {
    final supabase = _MockSupabaseClient();
    final goTrue = _MockGoTrueClient();
    when(() => supabase.auth).thenReturn(goTrue);
    when(() => goTrue.onAuthStateChange).thenAnswer((_) => const Stream<AuthState>.empty());

    await pumpScreen(
      tester,
      const LoginPage(),
      size: size,
      overrides: <Override>[
        supabaseClientProvider.overrideWithValue(supabase),
        authServiceProvider.overrideWithValue(_MockAuthService()),
        passkeyStateProvider.overrideWith(_FakePasskeyNotifier.new),
      ],
    );
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('仮登録画面', (tester, size) async {
    await pumpScreen(tester, const PreSignUp(), size: size);
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('仮登録の完了画面', (tester, size) async {
    await pumpScreen(tester, const PreSignUpCompletion(), size: size);
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('本登録画面（トークンが有効なとき）', (tester, size) async {
    await pumpScreen(
      tester,
      const SignUp(),
      size: size,
      overrides: <Override>[
        // トークンが無いと null になり、登録失敗画面に切り替わる。フォームを描画するため固定する
        preSignupUserProvider.overrideWith(
          (ref, token) async =>
              PreSignupUser(email: 'sample@example.com', expiresAt: DateTime(2100)),
        ),
      ],
    );
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('本登録画面（トークンが無効なとき＝登録失敗画面に切り替わる）', (tester, size) async {
    await pumpScreen(tester, const SignUp(), size: size);
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('本登録の完了画面', (tester, size) async {
    await pumpScreen(tester, const SignUpCompletion(), size: size);
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('本登録のエラー画面', (tester, size) async {
    await pumpScreen(tester, const SignUpError(), size: size);
    await tester.pumpAndSettle();
  });
}
