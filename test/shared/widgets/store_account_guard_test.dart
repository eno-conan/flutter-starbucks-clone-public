import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/data/repository/store_order_repository.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/orders.dart';
import 'package:testingapp/shared/widgets/store_account_guard.dart';

class _MockStoreOrderRepository extends Mock implements StoreOrderRepository {}

User _userWith(String id, {bool admin = false}) => User(
  id: id,
  appMetadata: admin ? const {'role': 'store_admin'} : const {},
  userMetadata: const {},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
  email: '$id@example.com',
);

void main() {
  const userSideMarker = '利用者側の画面';
  const storeSideMarker = '店舗側の注文一覧の目印';

  late _MockStoreOrderRepository repository;

  setUp(() {
    repository = _MockStoreOrderRepository();
  });

  /// [user] が null なら未ログイン。利用者側の画面を、見張りで包んで開く。
  Future<void> pumpGuarded(WidgetTester tester, {required User? user}) async {
    final router = GoRouter(
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, state) => const StoreAccountGuard(child: Text(userSideMarker)),
        ),
        GoRoute(
          path: StoreSideOrderList.routeName,
          builder: (context, state) => const Text(storeSideMarker),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith((ref) => Stream<User?>.value(user)),
          storeOrderRepositoryProvider.overrideWithValue(repository),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('StoreAccountGuard', () {
    testWidgets('店舗アカウントは、利用者側の画面を見られず、店舗側の注文一覧へ移されること', (tester) async {
      when(() => repository.getMyStoreNumber('store-user')).thenAnswer((_) async => '0011');

      await pumpGuarded(tester, user: _userWith('store-user'));

      expect(find.text(storeSideMarker), findsOneWidget);
      expect(find.text(userSideMarker), findsNothing);
    });

    testWidgets('管理者は、店舗かどうかの判定を待たずに、店舗側の注文一覧へ移され、利用者側は見られないこと', (tester) async {
      await pumpGuarded(tester, user: _userWith('admin', admin: true));

      expect(find.text(storeSideMarker), findsOneWidget);
      expect(find.text(userSideMarker), findsNothing);
      verifyNever(() => repository.getMyStoreNumber(any()));
    });

    testWidgets('user_metadata だけに role があるユーザーは、管理者として扱わず、利用者側を見られること', (tester) async {
      when(() => repository.getMyStoreNumber('fake')).thenAnswer((_) async => null);
      final fake = User(
        id: 'fake',
        appMetadata: const {},
        userMetadata: const {'role': 'store_admin'},
        aud: 'authenticated',
        createdAt: '2026-01-01T00:00:00Z',
      );

      await pumpGuarded(tester, user: fake);

      expect(find.text(userSideMarker), findsOneWidget);
    });

    testWidgets('店舗アカウントでない利用者は、そのまま利用者側の画面を見られること', (tester) async {
      when(() => repository.getMyStoreNumber('member')).thenAnswer((_) async => null);

      await pumpGuarded(tester, user: _userWith('member'));

      expect(find.text(userSideMarker), findsOneWidget);
      expect(find.text(storeSideMarker), findsNothing);
    });

    testWidgets('未ログインは、そのまま通し、店舗かどうかを問い合わせないこと', (tester) async {
      await pumpGuarded(tester, user: null);

      expect(find.text(userSideMarker), findsOneWidget);
      verifyNever(() => repository.getMyStoreNumber(any()));
    });

    testWidgets('店舗かどうかの取得に失敗したときは、利用者側として扱い、画面を見られること', (tester) async {
      when(() => repository.getMyStoreNumber('member')).thenThrow(Exception('network error'));

      await pumpGuarded(tester, user: _userWith('member'));

      expect(find.text(userSideMarker), findsOneWidget);
      expect(find.text(storeSideMarker), findsNothing);
    });

    testWidgets('判定が終わるまでは、利用者側の画面をそのまま出すこと（起動を遅らせない）', (tester) async {
      final pending = Completer<String?>();
      when(() => repository.getMyStoreNumber('member')).thenAnswer((_) => pending.future);

      final router = GoRouter(
        routes: <RouteBase>[
          GoRoute(
            path: '/',
            builder: (context, state) => const StoreAccountGuard(child: Text(userSideMarker)),
          ),
          GoRoute(
            path: StoreSideOrderList.routeName,
            builder: (context, state) => const Text(storeSideMarker),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => Stream<User?>.value(_userWith('member'))),
            storeOrderRepositoryProvider.overrideWithValue(repository),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      await tester.pump();

      // 判定の途中でも、利用者側の画面が出ている
      expect(find.text(userSideMarker), findsOneWidget);

      pending.complete(null);
      await tester.pumpAndSettle();
      expect(find.text(userSideMarker), findsOneWidget);
    });
  });
}
