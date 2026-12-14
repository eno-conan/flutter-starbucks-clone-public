import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/config/routes/auth_routes.dart';
import 'package:testingapp/provider/passkey_state_provider.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/provider/supabase_client_provider.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/orders.dart';
import 'package:testingapp/screens/starbucks_user_side/signin/login.dart';
import 'package:testingapp/services/auth_service.dart';

class _MockAuthService extends Mock implements AuthService {}

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

/// 実際の端末判定（プラットフォームチャネル）に触れない
class _FakePasskeyNotifier extends PasskeyNotifier {
  @override
  PasskeyState build() => const PasskeyState(hasCheckedAvailability: true);

  @override
  Future<bool> checkAvailability() async => false;
}

void main() {
  group('AuthRoutes.resolveLoginRedirect', () {
    test('店舗側の注文一覧のパスは、そのまま返すこと', () {
      expect(
        AuthRoutes.resolveLoginRedirect(StoreSideOrderList.routeName),
        StoreSideOrderList.routeName,
      );
    });

    test('指定が無いときは null を返すこと（ホームへ進む）', () {
      expect(AuthRoutes.resolveLoginRedirect(null), isNull);
    });

    test('許可していないパスや外部の URL は null を返すこと', () {
      expect(AuthRoutes.resolveLoginRedirect('/starbucks_setting_page'), isNull);
      expect(AuthRoutes.resolveLoginRedirect('https://example.com/'), isNull);
      expect(AuthRoutes.resolveLoginRedirect(''), isNull);
    });
  });

  group('ログイン画面のルート', () {
    Future<LoginPage> openLogin(WidgetTester tester, {required String location}) async {
      final supabase = _MockSupabaseClient();
      final goTrue = _MockGoTrueClient();
      when(() => supabase.auth).thenReturn(goTrue);
      when(() => goTrue.onAuthStateChange).thenAnswer((_) => const Stream<AuthState>.empty());

      final router = GoRouter(initialLocation: location, routes: AuthRoutes.routes);
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            supabaseClientProvider.overrideWithValue(supabase),
            authServiceProvider.overrideWithValue(_MockAuthService()),
            passkeyStateProvider.overrideWith(_FakePasskeyNotifier.new),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      return tester.widget<LoginPage>(find.byType(LoginPage));
    }

    testWidgets('許可された redirect が付くと、LoginPage に遷移先が渡ること', (tester) async {
      final location = Uri(
        path: LoginPage.routeName,
        queryParameters: {LoginPage.redirectQueryKey: StoreSideOrderList.routeName},
      ).toString();

      final page = await openLogin(tester, location: location);

      expect(page.redirectTo, StoreSideOrderList.routeName);
      // 店舗側から来たときは、Google ログインを出さず、タイトルを「店舗ログイン」にする
      expect(page.showGoogleLogin, isFalse);
      expect(page.title, '店舗ログイン');
    });

    testWidgets('redirect が無いと、遷移先は null（ホームへ進む）であること', (tester) async {
      final page = await openLogin(tester, location: LoginPage.routeName);

      expect(page.redirectTo, isNull);
      // 利用者側のログインでは、Google ログインを出し、タイトルは「会員ログイン」
      expect(page.showGoogleLogin, isTrue);
      expect(page.title, '会員ログイン');
    });

    testWidgets('許可されていない redirect は、無視されること', (tester) async {
      final location = Uri(
        path: LoginPage.routeName,
        queryParameters: {LoginPage.redirectQueryKey: 'https://example.com/'},
      ).toString();

      final page = await openLogin(tester, location: location);

      expect(page.redirectTo, isNull);
      // 許可されていない遷移先では、店舗側のログインとは扱わない（Google ログインを出し、会員ログイン）
      expect(page.showGoogleLogin, isTrue);
      expect(page.title, '会員ログイン');
    });
  });
}
