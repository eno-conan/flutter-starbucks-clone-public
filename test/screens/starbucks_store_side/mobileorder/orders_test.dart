import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/app/launcher.dart';
import 'package:testingapp/constants/provided_status.dart';
import 'package:testingapp/core/models/store_order.dart';
import 'package:testingapp/data/repository/store_order_repository.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/order_detail.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/orders.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/widgets/order_status_badge.dart';
import 'package:testingapp/screens/starbucks_store_side/setting/main.dart';
import 'package:testingapp/services/auth_service.dart';

class _MockAuthService extends Mock implements AuthService {}

class _MockStoreOrderRepository extends Mock implements StoreOrderRepository {}

User _userWith(String id, {bool admin = false}) => User(
  id: id,
  appMetadata: admin ? const {'role': 'store_admin'} : const {},
  userMetadata: const {},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
  email: '$id@example.com',
);

// Supabase は、購読の直後に現在のセッションを流し、そのあとの変化を流す。それと同じ順序にする
Stream<User?> _authStream(User? initial, Stream<User?> later) async* {
  yield initial;
  yield* later;
}

StoreOrder _order(
  String pickupNumber, {
  ProvidedStatus status = ProvidedStatus.pending,
  DateTime? createdAt,
  List<int> counts = const [1],
}) => StoreOrder(
  orderId: 'order-1',
  storeNumber: '0011',
  storeName: 'テスト店',
  providedStatus: status,
  usage: 1,
  pickupNumber: pickupNumber,
  createdAt: createdAt ?? DateTime.now(),
  items: [
    for (var i = 0; i < counts.length; i++)
      StoreOrderItem(
        detailId: 'd$i',
        productName: '商品$i',
        temperatureType: 'HOT',
        sizeName: 'Tall',
        count: counts[i],
      ),
  ],
);

void main() {
  const loginPrompt = 'ログインは済んでいますか？';
  const noOrders = '現在、注文はありません';
  const notAvailable = 'このアカウントは店舗側では利用できません';

  late _MockAuthService authService;
  late _MockStoreOrderRepository repository;
  late StreamController<User?> authEvents;
  late List<StoreOrder> ordersFromServer;

  setUp(() {
    authService = _MockAuthService();
    repository = _MockStoreOrderRepository();
    authEvents = StreamController<User?>.broadcast();
    addTearDown(authEvents.close);
    ordersFromServer = [];

    when(() => repository.getStoreOrders(any())).thenAnswer((_) async => ordersFromServer);
    // 既定は、店舗アカウント（store_profiles に紐づく）
    when(() => repository.getMyStoreNumber(any())).thenAnswer((_) async => '0011');
  });

  /// [loginUserId] が null なら未ログインで開く。
  Future<void> pumpOrders(
    WidgetTester tester, {
    String? loginUserId,
    User? authUser,
    bool detailReturns = false,
  }) async {
    when(() => authService.checkUserLoginStatus()).thenReturn(loginUserId);

    final router = GoRouter(
      routes: <RouteBase>[
        GoRoute(path: '/', builder: (context, state) => const StoreSideOrderList()),
        GoRoute(
          path: StoreSideOrderDetail.routeName,
          builder: (context, state) => Scaffold(
            body: Column(
              children: [
                Text('詳細の目印 ${(state.extra! as StoreOrder).pickupNumber}'),
                TextButton(
                  onPressed: () => context.pop(detailReturns),
                  child: const Text('詳細を閉じる'),
                ),
              ],
            ),
          ),
        ),
        GoRoute(
          path: StoreSideSetting.routeName,
          builder: (context, state) => const Text('設定画面の目印'),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(authService),
          storeOrderRepositoryProvider.overrideWithValue(repository),
          authStateProvider.overrideWith(
            (ref) => _authStream(
              authUser ?? (loginUserId == null ? null : _userWith(loginUserId)),
              authEvents.stream,
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  final settingsIcon = find.byIcon(Icons.settings_outlined);

  group('StoreSideOrderList の戻る操作', () {
    testWidgets('戻る操作で、ホームへ進めず留める指定つきで、ランチャー画面（/）へ遷移すること', (tester) async {
      when(() => authService.checkUserLoginStatus()).thenReturn(null);
      Object? extraOfLauncher;
      final router = GoRouter(
        initialLocation: StoreSideOrderList.routeName,
        routes: <RouteBase>[
          GoRoute(
            path: '/',
            builder: (context, state) {
              extraOfLauncher = state.extra;
              return const Text('ランチャー画面の目印');
            },
          ),
          GoRoute(
            path: StoreSideOrderList.routeName,
            builder: (context, state) => const StoreSideOrderList(),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(authService),
            storeOrderRepositoryProvider.overrideWithValue(repository),
            authStateProvider.overrideWith((ref) => _authStream(null, authEvents.stream)),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(loginPrompt), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('ランチャー画面の目印'), findsOneWidget);
      expect(extraOfLauncher, {LauncherPage.stayOnLauncherExtraKey: true});
    });
  });

  group('StoreSideOrderList の状態ごとの表示', () {
    testWidgets('未ログインでは、ログインを促し、「ログイン」ボタンを出し、歯車は出さず、注文を取得しないこと', (tester) async {
      await pumpOrders(tester);

      expect(find.text(loginPrompt), findsOneWidget);
      expect(find.text('ログイン'), findsOneWidget);
      expect(settingsIcon, findsNothing);
      verifyNever(() => repository.getStoreOrders(any()));
    });

    testWidgets('ログイン済みで注文が無いときは、「現在、注文はありません」を出すこと', (tester) async {
      await pumpOrders(tester, loginUserId: 'user-1');

      expect(find.text(noOrders), findsOneWidget);
      expect(find.text(loginPrompt), findsNothing);
    });

    testWidgets('ログイン済みでは、中央にログアウトや「ログイン」を出さず、右上の歯車だけを出すこと', (tester) async {
      await pumpOrders(tester, loginUserId: 'user-1');

      expect(find.text('ログアウト'), findsNothing);
      expect(find.text('ログイン'), findsNothing);
      expect(find.textContaining('ログイン中'), findsNothing);
      expect(settingsIcon, findsOneWidget);
    });

    testWidgets('ログイン済みで注文があるときは、店舗名と受取番号を出し、「注文はありません」は出さないこと', (tester) async {
      ordersFromServer = [_order('A123')];

      await pumpOrders(tester, loginUserId: 'user-1');

      expect(find.text('対象店舗：テスト店'), findsOneWidget);
      expect(find.text('A123'), findsOneWidget);
      expect(find.text(noOrders), findsNothing);
    });

    testWidgets('店舗アカウントでないユーザーには、利用できない旨を出し、注文を取得しないこと', (tester) async {
      when(() => repository.getMyStoreNumber('user-1')).thenAnswer((_) async => null);

      await pumpOrders(tester, loginUserId: 'user-1');

      expect(find.text(notAvailable), findsOneWidget);
      expect(find.text(noOrders), findsNothing);
      verifyNever(() => repository.getStoreOrders(any()));
      // ログアウトできるよう、歯車は出す
      expect(settingsIcon, findsOneWidget);
    });

    testWidgets('管理者には、管理者向けの案内を出し、注文も店舗の判定も取得せず、歯車は出すこと', (tester) async {
      await pumpOrders(tester, loginUserId: 'admin', authUser: _userWith('admin', admin: true));

      expect(find.text('管理者アカウントです。右上の設定から店舗アカウントを追加できます'), findsOneWidget);
      expect(find.text(notAvailable), findsNothing);
      expect(find.text(noOrders), findsNothing);
      verifyNever(() => repository.getStoreOrders(any()));
      verifyNever(() => repository.getMyStoreNumber(any()));
      expect(settingsIcon, findsOneWidget);
    });

    testWidgets('歯車を押すと、店舗側の設定画面へ進むこと', (tester) async {
      await pumpOrders(tester, loginUserId: 'user-1');

      await tester.tap(settingsIcon);
      await tester.pumpAndSettle();

      expect(find.text('設定画面の目印'), findsOneWidget);
    });
  });

  group('StoreSideOrderList の注文カード', () {
    testWidgets('受取番号・商品の点数（明細の合計）・状態バッジを出すこと', (tester) async {
      ordersFromServer = [
        _order('A123', status: ProvidedStatus.preparing, counts: [2, 3]),
      ];

      await pumpOrders(tester, loginUserId: 'user-1');

      expect(find.text('A123'), findsOneWidget);
      expect(find.text('5 点'), findsOneWidget);
      expect(find.widgetWithText(OrderStatusBadge, '準備完了'), findsOneWidget);
    });

    testWidgets('未受付の注文には「未受付」のバッジを出し、「Ready」「Recieved」のボタンは出さないこと', (tester) async {
      ordersFromServer = [_order('A123')];

      await pumpOrders(tester, loginUserId: 'user-1');

      expect(find.widgetWithText(OrderStatusBadge, '未受付'), findsOneWidget);
      expect(find.text('Ready'), findsNothing);
      expect(find.text('Recieved'), findsNothing);
    });

    testWidgets('今日の注文は時刻（HH:mm）だけ、今日でない注文は日付（M/d）も出すこと', (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 9, 5);
      final old = DateTime(now.year, now.month, now.day, 14, 30).subtract(const Duration(days: 3));
      ordersFromServer = [_order('A1', createdAt: today)];

      await pumpOrders(tester, loginUserId: 'user-1');
      expect(find.text('注文時刻 09:05'), findsOneWidget);

      ordersFromServer = [_order('A2', createdAt: old)];
      authEvents.add(_userWith('user-2'));
      await tester.pumpAndSettle();
      expect(find.text('注文時刻 ${old.month}/${old.day} 14:30'), findsOneWidget);
    });

    testWidgets('カードを押すと、詳細へ進むこと', (tester) async {
      ordersFromServer = [_order('A123')];
      await pumpOrders(tester, loginUserId: 'user-1');

      await tester.tap(find.text('A123'));
      await tester.pumpAndSettle();

      expect(find.text('詳細の目印 A123'), findsOneWidget);
    });

    testWidgets('詳細が true（更新した）で戻ったら、注文を再取得すること', (tester) async {
      ordersFromServer = [_order('A123')];
      await pumpOrders(tester, loginUserId: 'user-1', detailReturns: true);
      clearInteractions(repository);

      await tester.tap(find.text('A123'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('詳細を閉じる'));
      await tester.pumpAndSettle();

      verify(() => repository.getStoreOrders('user-1')).called(1);
    });

    testWidgets('詳細が更新せずに戻ったら（false）、再取得しないこと', (tester) async {
      ordersFromServer = [_order('A123')];
      await pumpOrders(tester, loginUserId: 'user-1');
      clearInteractions(repository);

      await tester.tap(find.text('A123'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('詳細を閉じる'));
      await tester.pumpAndSettle();

      verifyNever(() => repository.getStoreOrders(any()));
    });
  });

  group('StoreSideOrderList の認証状態への追従', () {
    // ログイン画面は context.go で戻るため、下にあった画面は作り直されない。
    // そのため、画面は認証状態の変化に追従して、表示と一覧を更新する必要がある。
    testWidgets('ログイン画面から戻って認証状態が変わると、画面が作り直されなくても、注文一覧を再取得して表示すること', (tester) async {
      await pumpOrders(tester);
      expect(find.text(loginPrompt), findsOneWidget);

      // ログインに成功した（サーバーから注文が返るようになり、認証イベントが届く）
      ordersFromServer = [_order('A123')];
      authEvents.add(_userWith('user-1'));
      await tester.pumpAndSettle();

      verify(() => repository.getStoreOrders('user-1')).called(1);
      expect(find.text('A123'), findsOneWidget);
      expect(find.text(loginPrompt), findsNothing);
      expect(find.text('ログイン'), findsNothing);
      expect(settingsIcon, findsOneWidget);
    });

    testWidgets('ログアウトの認証状態になると、注文を消し、ログインを促す表示に戻ること', (tester) async {
      ordersFromServer = [_order('A123')];
      await pumpOrders(tester, loginUserId: 'user-1');
      expect(find.text('A123'), findsOneWidget);

      authEvents.add(null);
      await tester.pumpAndSettle();

      expect(find.text('A123'), findsNothing);
      expect(find.text(loginPrompt), findsOneWidget);
      expect(find.text('ログイン'), findsOneWidget);
      expect(settingsIcon, findsNothing);
    });

    testWidgets('同じユーザーの認証状態が続いても（トークン更新など）、再取得を繰り返さないこと', (tester) async {
      await pumpOrders(tester, loginUserId: 'user-1');
      verify(() => repository.getStoreOrders('user-1')).called(1);

      authEvents.add(_userWith('user-1'));
      authEvents.add(_userWith('user-1'));
      await tester.pumpAndSettle();

      verifyNever(() => repository.getStoreOrders(any()));
    });

    testWidgets('店舗アカウントでないユーザーでログインし直すと、利用できない旨に変わること', (tester) async {
      when(() => repository.getMyStoreNumber('user-2')).thenAnswer((_) async => null);
      await pumpOrders(tester);

      authEvents.add(_userWith('user-2'));
      await tester.pumpAndSettle();

      expect(find.text(notAvailable), findsOneWidget);
      verifyNever(() => repository.getStoreOrders(any()));
    });
  });
}
