import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/app/launcher.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/orders.dart';
import 'package:testingapp/screens/starbucks_store_side/setting/main.dart';
import 'package:testingapp/services/auth_service.dart';

class _MockAuthService extends Mock implements AuthService {}

User _store({bool admin = false}) => User(
  id: 'store-user',
  appMetadata: admin ? const {'role': 'store_admin'} : const {},
  userMetadata: const {},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
  email: 'store@example.com',
);

void main() {
  const ordersMarker = '注文一覧の目印';
  const menuMarker = 'ランチャー画面（会員・店舗・POC を選ぶ画面）の目印';
  const passkeyMarker = 'パスキー設定画面の目印';
  const createMarker = '店舗アカウント追加画面の目印';

  late _MockAuthService authService;

  setUp(() {
    authService = _MockAuthService();
    when(() => authService.signOutWithEmailAndPassword()).thenAnswer((_) async {});
  });

  /// 注文一覧の上に、設定画面を重ねて開く（実際の遷移と同じ）。
  Future<void> pumpSettings(WidgetTester tester, {bool admin = false}) async {
    final router = GoRouter(
      initialLocation: StoreSideOrderList.routeName,
      routes: <RouteBase>[
        GoRoute(
          path: StoreSideOrderList.routeName,
          builder: (context, state) => const Text(ordersMarker),
        ),
        // ログアウトのあとの行き先（実際のアプリと同じパス）
        GoRoute(path: LauncherPage.routeName, builder: (context, state) => const Text(menuMarker)),
        GoRoute(
          path: StoreSideSetting.routeName,
          builder: (context, state) => const StoreSideSetting(),
        ),
        GoRoute(
          path: StoreSideSetting.passkeyRouteName,
          builder: (context, state) => const Text(passkeyMarker),
        ),
        GoRoute(
          path: StoreSideSetting.createStoreAccountRouteName,
          builder: (context, state) => const Text(createMarker),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(authService),
          authStateProvider.overrideWith((ref) => Stream<User?>.value(_store(admin: admin))),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(router.push<void>(StoreSideSetting.routeName));
    await tester.pumpAndSettle();
  }

  // ダイアログの確認ボタン（FilledButton）。設定画面側のボタンは OutlinedButton。
  final confirmButton = find.widgetWithText(FilledButton, 'ログアウト');

  group('StoreSideSetting', () {
    testWidgets('ログイン中のメールアドレスと、「パスキー」「ログアウト」を表示すること', (tester) async {
      await pumpSettings(tester);

      expect(find.text('設定'), findsOneWidget);
      expect(find.text('store@example.com'), findsOneWidget);
      expect(find.text('パスキー'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'ログアウト'), findsOneWidget);
    });

    testWidgets('管理者でなければ、「店舗アカウントを追加」を出さないこと', (tester) async {
      await pumpSettings(tester);

      expect(find.text('店舗アカウントを追加'), findsNothing);
    });

    testWidgets('管理者には「店舗アカウントを追加」を「パスキー」の下に出し、押すと追加画面へ進むこと', (tester) async {
      await pumpSettings(tester, admin: true);

      expect(
        tester.getTopLeft(find.text('店舗アカウントを追加')).dy,
        greaterThan(tester.getTopLeft(find.text('パスキー')).dy),
      );

      await tester.tap(find.text('店舗アカウントを追加'));
      await tester.pumpAndSettle();

      expect(find.text(createMarker), findsOneWidget);
    });

    testWidgets('「パスキー」を押すと、パスキー設定画面へ進み、戻ると設定画面に戻ること', (tester) async {
      await pumpSettings(tester);

      await tester.tap(find.text('パスキー'));
      await tester.pumpAndSettle();
      expect(find.text(passkeyMarker), findsOneWidget);

      Navigator.of(tester.element(find.text(passkeyMarker))).pop();
      await tester.pumpAndSettle();

      expect(find.text('設定'), findsOneWidget);
    });

    testWidgets('「ログアウト」を押すと、すぐにはサインアウトせず、確認ダイアログを出すこと', (tester) async {
      await pumpSettings(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, 'ログアウト'));
      await tester.pumpAndSettle();

      expect(find.text('ログアウトしますか？'), findsOneWidget);
      verifyNever(() => authService.signOutWithEmailAndPassword());
    });

    testWidgets('確認でキャンセルすると、サインアウトせず、設定画面に留まること', (tester) async {
      await pumpSettings(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'ログアウト'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();

      verifyNever(() => authService.signOutWithEmailAndPassword());
      expect(find.text('store@example.com'), findsOneWidget);
    });

    testWidgets('確認で「ログアウト」を押すと、サインアウトして、ランチャー画面（会員・店舗・POC を選ぶ画面）へ進むこと', (tester) async {
      await pumpSettings(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'ログアウト'));
      await tester.pumpAndSettle();

      await tester.tap(confirmButton);
      await tester.pumpAndSettle();

      verify(() => authService.signOutWithEmailAndPassword()).called(1);
      // 注文一覧ではなく、ランチャー画面へ進む（会員側のログアウトと同じ遷移先）
      expect(find.text(menuMarker), findsOneWidget);
      expect(find.text(ordersMarker), findsNothing);
      expect(find.text('設定'), findsNothing);
    });

    testWidgets('サインアウト中は、画面全体をローディングだけにし、完了するとランチャー画面へ進むこと', (tester) async {
      final signOut = Completer<void>();
      when(() => authService.signOutWithEmailAndPassword()).thenAnswer((_) => signOut.future);
      await pumpSettings(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'ログアウト'));
      await tester.pumpAndSettle();

      await tester.tap(confirmButton);
      await tester.pump();

      // 中央にローディング 1 つだけ。メールアドレス・設定の項目・戻る矢印は出ない
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('store@example.com'), findsNothing);
      expect(find.text('設定'), findsNothing);
      expect(find.byIcon(Icons.arrow_back_ios_new), findsNothing);
      expect(find.text(menuMarker), findsNothing);

      signOut.complete();
      await tester.pumpAndSettle();

      expect(find.text(menuMarker), findsOneWidget);
    });

    testWidgets('サインアウトに失敗したときは、メッセージを出し、設定画面に留まること', (tester) async {
      when(() => authService.signOutWithEmailAndPassword()).thenThrow(Exception('network error'));
      await pumpSettings(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'ログアウト'));
      await tester.pumpAndSettle();

      await tester.tap(confirmButton);
      await tester.pumpAndSettle();

      expect(find.text('サインアウトに失敗しました。'), findsOneWidget);
      expect(find.text('設定'), findsOneWidget);
      // ローディングは外れ、メールアドレスが再び見える
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('store@example.com'), findsOneWidget);
      // 失敗したときは、ランチャー画面へ進まない
      expect(find.text(menuMarker), findsNothing);
    });

    testWidgets('戻る矢印を押すと、注文一覧へ戻ること', (tester) async {
      await pumpSettings(tester);

      await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
      await tester.pumpAndSettle();

      expect(find.text(ordersMarker), findsOneWidget);
    });
  });
}
