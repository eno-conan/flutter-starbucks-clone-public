import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/orders.dart';
import 'package:testingapp/screens/starbucks_user_side/signin/login.dart';
import 'package:testingapp/services/auth_service.dart';

class _MockAuthService extends Mock implements AuthService {}

void main() {
  late _MockAuthService authService;

  setUp(() {
    authService = _MockAuthService();
  });

  /// ButtonLogin を描画する。ログイン画面は、受け取ったクエリを表示するだけの画面に差し替える。
  Future<void> pumpButton(WidgetTester tester) async {
    final router = GoRouter(
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: ButtonLogin()),
        ),
        GoRoute(
          path: LoginPage.routeName,
          builder: (context, state) =>
              Text('ログイン画面 redirect=${state.uri.queryParameters[LoginPage.redirectQueryKey]}'),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [authServiceProvider.overrideWithValue(authService)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('ButtonLogin', () {
    testWidgets('「ログイン」を押すと、店舗側へ戻す指定つきでログイン画面へ進むこと', (tester) async {
      await pumpButton(tester);

      await tester.tap(find.text('ログイン'));
      await tester.pumpAndSettle();

      expect(find.text('ログイン画面 redirect=${StoreSideOrderList.routeName}'), findsOneWidget);
    });

    testWidgets('「ログイン」を押しても、固定のアカウントでサインインしないこと', (tester) async {
      await pumpButton(tester);

      await tester.tap(find.text('ログイン'));
      await tester.pumpAndSettle();

      verifyNever(() => authService.signInWithEmailAndPassword(any(), any()));
    });
  });
}
