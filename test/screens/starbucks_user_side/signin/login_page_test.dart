import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/provider/passkey_state_provider.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/provider/supabase_client_provider.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/orders.dart';
import 'package:testingapp/screens/starbucks_store_side/setting/admin_mfa.dart';
import 'package:testingapp/screens/starbucks_user_side/home/main.dart';
import 'package:testingapp/screens/starbucks_user_side/signin/login.dart';
import 'package:testingapp/services/auth_service.dart';

import '../../../helpers/tier1_screen.dart';

class _MockAuthService extends Mock implements AuthService {}

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

/// 実際の端末判定（プラットフォームチャネル）に触れず、利用可否を固定する
class _FakePasskeyNotifier extends PasskeyNotifier {
  _FakePasskeyNotifier({required this.available});

  final bool available;

  @override
  PasskeyState build() {
    return PasskeyState(isAvailable: available, hasCheckedAvailability: true);
  }

  @override
  Future<bool> checkAvailability() async => available;
}

void main() {
  const passkeyLabel = 'パスキーでログイン';
  const googleLabel = 'Googleログイン';

  Future<void> pumpLogin(
    WidgetTester tester, {
    required bool passkeyAvailable,
    Size size = defaultPhoneSize,
    bool showGoogleLogin = true,
    String title = '会員ログイン',
  }) async {
    final supabase = _MockSupabaseClient();
    final goTrue = _MockGoTrueClient();
    when(() => supabase.auth).thenReturn(goTrue);
    when(() => goTrue.onAuthStateChange).thenAnswer((_) => const Stream<AuthState>.empty());

    await pumpScreen(
      tester,
      LoginPage(showGoogleLogin: showGoogleLogin, title: title),
      size: size,
      overrides: <Override>[
        supabaseClientProvider.overrideWithValue(supabase),
        authServiceProvider.overrideWithValue(_MockAuthService()),
        passkeyStateProvider.overrideWith(() => _FakePasskeyNotifier(available: passkeyAvailable)),
      ],
    );
    await tester.pumpAndSettle();
  }

  double top(WidgetTester tester, Finder finder) => tester.getTopLeft(finder).dy;

  group('LoginPage', () {
    testWidgets('パスキーが使える端末では、パスキー・Google・メールの順に並ぶこと', (tester) async {
      await pumpLogin(tester, passkeyAvailable: true);

      final passkey = top(tester, find.text(passkeyLabel));
      final google = top(tester, find.text(googleLabel));
      final email = top(tester, find.byKey(const Key('login_form_email')));

      expect(passkey, lessThan(google));
      expect(google, lessThan(email));
    });

    testWidgets('パスキーが使えない端末では、パスキーのボタンを出さず、Google・メールの順に並ぶこと', (tester) async {
      await pumpLogin(tester, passkeyAvailable: false);

      final google = top(tester, find.text(googleLabel));
      final email = top(tester, find.byKey(const Key('login_form_email')));

      expect(find.text(passkeyLabel), findsNothing);
      expect(google, lessThan(email));
    });

    testWidgets('Google ログインを出さない指定（店舗側）では、Google のボタンを出さず、パスキー・メールだけが並ぶこと', (tester) async {
      await pumpLogin(tester, passkeyAvailable: true, showGoogleLogin: false);

      final passkey = top(tester, find.text(passkeyLabel));
      final email = top(tester, find.byKey(const Key('login_form_email')));

      expect(find.text(googleLabel), findsNothing);
      expect(passkey, lessThan(email));
      expect(find.byKey(const Key('login_form_password')), findsOneWidget);
    });

    testWidgets('タイトルの既定は「会員ログイン」で、「店舗ログイン」を指定すると、その文言に変わること', (tester) async {
      await pumpLogin(tester, passkeyAvailable: true);
      expect(find.text('会員ログイン'), findsOneWidget);
      expect(find.text('店舗ログイン'), findsNothing);

      await pumpLogin(tester, passkeyAvailable: true, title: '店舗ログイン');
      expect(find.text('店舗ログイン'), findsOneWidget);
      expect(find.text('会員ログイン'), findsNothing);
    });

    testWidgets('メールとパスワードの入力欄が、結合テストが使うキーで見つかること', (tester) async {
      await pumpLogin(tester, passkeyAvailable: true);

      expect(find.byKey(const Key('login_form_email')), findsOneWidget);
      expect(find.byKey(const Key('login_form_password')), findsOneWidget);
    });

    testWidgets('キーボードが出ても、スクロールすればメール欄がキーボードの上に見えること', (tester) async {
      // 最下部にあるメール欄がキーボードに隠れないことを確認する（小さめの端末）
      const size = Size(360, 640);
      const keyboardHeight = 280.0;
      await pumpLogin(tester, passkeyAvailable: true, size: size);

      tester.view.viewInsets = const FakeViewPadding(bottom: keyboardHeight * 3.0);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();

      final emailField = find.byKey(const Key('login_form_email'));
      await tester.ensureVisible(emailField);
      await tester.pumpAndSettle();

      final bottom = tester.getBottomLeft(emailField).dy;
      expect(bottom, lessThanOrEqualTo(size.height - keyboardHeight));
    });
  });

  group('LoginPage のログイン後の遷移先', () {
    /// ログイン画面と、遷移先の目印だけを持つ最小のルートで描画する。
    Future<void> pumpLoginWithDestinations(
      WidgetTester tester, {
      String? redirectTo,
      User? currentUser,
    }) async {
      final supabase = _MockSupabaseClient();
      final goTrue = _MockGoTrueClient();
      when(() => supabase.auth).thenReturn(goTrue);
      when(() => goTrue.currentUser).thenReturn(currentUser);
      when(() => goTrue.onAuthStateChange).thenAnswer((_) => const Stream<AuthState>.empty());

      final authService = _MockAuthService();
      when(() => authService.retrieveLoginUser()).thenAnswer((_) async => null);
      when(() => authService.signInWithEmailAndPassword(any(), any())).thenAnswer((_) async {});

      final router = GoRouter(
        routes: <RouteBase>[
          GoRoute(
            path: '/',
            builder: (context, state) => LoginPage(redirectTo: redirectTo),
          ),
          GoRoute(path: Home.routeName, builder: (context, state) => const Text('ホームの目印')),
          GoRoute(
            path: StoreSideOrderList.routeName,
            builder: (context, state) => const Text('店舗側の注文一覧の目印'),
          ),
          GoRoute(
            path: AdminMfaScreen.routeName,
            builder: (context, state) =>
                Text('MFAの目印:${state.uri.queryParameters[AdminMfaScreen.redirectQueryKey]}'),
          ),
        ],
      );
      addTearDown(router.dispose);

      tester.view.physicalSize = defaultPhoneSize * 3.0;
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            supabaseClientProvider.overrideWithValue(supabase),
            authServiceProvider.overrideWithValue(authService),
            passkeyStateProvider.overrideWith(() => _FakePasskeyNotifier(available: false)),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> loginWithEmail(WidgetTester tester) async {
      await tester.enterText(find.byKey(const Key('login_form_email')), 'store@example.com');
      await tester.enterText(find.byKey(const Key('login_form_password')), 'dummy-password');
      await tester.pump();
      final loginButton = find.text('ログイン');
      await tester.ensureVisible(loginButton);
      await tester.tap(loginButton);
      await tester.pumpAndSettle();
    }

    testWidgets('遷移先の指定が無いと、ログイン後はホームへ進むこと', (tester) async {
      await pumpLoginWithDestinations(tester);

      await loginWithEmail(tester);

      expect(find.text('ホームの目印'), findsOneWidget);
      expect(find.text('店舗側の注文一覧の目印'), findsNothing);
    });

    testWidgets('遷移先を指定すると、ログイン後はその画面へ進み、ホームへは進まないこと', (tester) async {
      await pumpLoginWithDestinations(tester, redirectTo: StoreSideOrderList.routeName);

      await loginWithEmail(tester);

      expect(find.text('店舗側の注文一覧の目印'), findsOneWidget);
      expect(find.text('ホームの目印'), findsNothing);
    });

    User userWithRole(String? role) => User(
      id: 'u1',
      appMetadata: role == null ? const {} : {'role': role},
      userMetadata: const {'role': 'store_admin'}, // 利用者が書き換えられる値。管理者の判定に使わない
      aud: 'authenticated',
      createdAt: '2026-01-01T00:00:00Z',
    );

    testWidgets('管理者がログインすると、元の遷移先ではなく、認証アプリでの確認へ進むこと', (tester) async {
      await pumpLoginWithDestinations(
        tester,
        redirectTo: StoreSideOrderList.routeName,
        currentUser: userWithRole('store_admin'),
      );

      await loginWithEmail(tester);

      expect(find.text('MFAの目印:${StoreSideOrderList.routeName}'), findsOneWidget);
      expect(find.text('店舗側の注文一覧の目印'), findsNothing);
    });

    testWidgets('管理者が遷移先の指定なしでログインすると、ホームを遷移先として確認へ進むこと', (tester) async {
      await pumpLoginWithDestinations(tester, currentUser: userWithRole('store_admin'));

      await loginWithEmail(tester);

      expect(find.text('MFAの目印:${Home.routeName}'), findsOneWidget);
    });

    testWidgets('管理者でないユーザーは、user_metadata に store_admin があっても、確認を挟まず進むこと', (tester) async {
      await pumpLoginWithDestinations(
        tester,
        redirectTo: StoreSideOrderList.routeName,
        currentUser: userWithRole(null),
      );

      await loginWithEmail(tester);

      expect(find.text('店舗側の注文一覧の目印'), findsOneWidget);
      expect(find.textContaining('MFAの目印'), findsNothing);
    });
  });
}
