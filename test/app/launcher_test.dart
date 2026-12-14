import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/app/launcher.dart';
import 'package:testingapp/app/launcher_layout.dart';
import 'package:testingapp/data/repository/store_order_repository.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/orders.dart';
import 'package:testingapp/screens/starbucks_user_side/home/main.dart';
import 'package:testingapp/screens/starbucks_user_side/signin/login.dart';
import 'package:testingapp/services/auth_service.dart';

class _MockStoreOrderRepository extends Mock implements StoreOrderRepository {}

class _MockAuthService extends Mock implements AuthService {}

User _userWith({required String id, required String email, bool admin = false}) => User(
  id: id,
  appMetadata: admin ? const {'role': 'store_admin'} : const {},
  userMetadata: const {},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
  email: email,
);

void main() {
  const menuMarker = 'Starbucks Store Side';
  // 利用者側のランチャー画面項目（店舗アカウントには出さない）
  const userSideLabels = ['Starbucks User Side'];
  // ランチャー画面から外した項目（出ないこと）
  const removedLabels = ['SignUp', 'poc'];
  const homeMarker = 'ホームの目印';
  const ordersMarker = '注文一覧の目印';

  late _MockStoreOrderRepository repository;
  late _MockAuthService authService;

  setUp(() {
    repository = _MockStoreOrderRepository();
    authService = _MockAuthService();
    when(() => authService.checkUserLoginStatus()).thenReturn(null);
  });

  /// ランチャー画面を描画し、使ったルーターを返す（戻る操作の検証に使う）。
  ///
  /// [user] は起動時に取得したユーザー。アイコンを押したときのログイン状態は、
  /// `authService.checkUserLoginStatus()`（setUp で未ログイン）で決まる。
  Future<GoRouter> pumpMenu(
    WidgetTester tester, {
    required User? user,
    bool stayOnLauncher = false,
    Exception? initialAuthError,
  }) async {
    final router = GoRouter(
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, state) => LauncherGate(stayOnLauncher: stayOnLauncher),
        ),
        GoRoute(path: Home.routeName, builder: (context, state) => const Text(homeMarker)),
        GoRoute(
          path: StoreSideOrderList.routeName,
          builder: (context, state) => const Text(ordersMarker),
        ),
        // ログイン画面は、受け取ったクエリ（遷移先）を表示するだけの画面に差し替える
        GoRoute(
          path: LoginPage.routeName,
          builder: (context, state) =>
              Text('ログイン画面の目印: ${state.uri.queryParameters[LoginPage.redirectQueryKey]}'),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialAuthStateProvider.overrideWith((ref) async {
            if (initialAuthError case final error?) {
              throw error;
            }
            return user;
          }),
          authStateProvider.overrideWith((ref) => const Stream<User?>.empty()),
          storeOrderRepositoryProvider.overrideWithValue(repository),
          authServiceProvider.overrideWithValue(authService),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  /// 領域の中心は斜めの境目に当たるため、上の領域は上寄り、下の領域は下寄りの位置をタップする。
  Future<void> tapRegion(WidgetTester tester, {required bool upper}) async {
    final rect = tester.getRect(find.byType(LauncherLayout));
    await tester.tapAt(rect.topLeft + Offset(rect.width / 2, rect.height * (upper ? 0.15 : 0.9)));
  }

  group('LauncherGate のログイン済みユーザーの行き先', () {
    testWidgets('未ログインのときは、ランチャー画面を表示すること', (tester) async {
      await pumpMenu(tester, user: null);

      expect(find.text(menuMarker), findsOneWidget);
      expect(find.text(homeMarker), findsNothing);
    });

    testWidgets('未ログインのランチャー画面には、利用者側・店舗側の 2 項目だけが並ぶこと', (tester) async {
      await pumpMenu(tester, user: null);

      for (final label in userSideLabels) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text(menuMarker), findsOneWidget);
      for (final label in removedLabels) {
        expect(find.text(label), findsNothing);
      }
    });

    testWidgets('認証状態の取得に失敗したときは、未ログインとして、すべての項目が並ぶこと', (tester) async {
      await pumpMenu(tester, user: null, initialAuthError: Exception('auth error'));

      expect(find.text(homeMarker), findsNothing);
      expect(find.text(menuMarker), findsOneWidget);
      for (final label in userSideLabels) {
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('店舗アカウントのランチャー画面には、店舗側の項目だけが並び、利用者側の項目は出ないこと', (tester) async {
      when(() => repository.getMyStoreNumber('store-0002')).thenAnswer((_) async => '0002');

      await pumpMenu(
        tester,
        user: _userWith(id: 'store-0002', email: '0002@gmail.com'),
      );

      expect(find.text(menuMarker), findsOneWidget);
      for (final label in userSideLabels) {
        expect(find.text(label), findsNothing);
      }
    });

    testWidgets('管理者は、ホームへ飛ばされず、店舗側の項目だけが並び、店舗かどうかを問い合わせないこと', (tester) async {
      await pumpMenu(
        tester,
        user: _userWith(id: 'admin', email: 'admin@example.com', admin: true),
      );

      expect(find.text(menuMarker), findsOneWidget);
      expect(find.text(homeMarker), findsNothing);
      for (final label in userSideLabels) {
        expect(find.text(label), findsNothing);
      }
      verifyNever(() => repository.getMyStoreNumber(any()));
    });

    testWidgets('store_profiles に紐づかないユーザーは、ホームへ進むこと', (tester) async {
      when(() => repository.getMyStoreNumber('user-1')).thenAnswer((_) async => null);

      await pumpMenu(
        tester,
        user: _userWith(id: 'user-1', email: 'member@example.com'),
      );

      expect(find.text(homeMarker), findsOneWidget);
      expect(find.text(menuMarker), findsNothing);
    });

    testWidgets('店舗アカウントは、メールの接頭辞に関わらず、ランチャー画面に留まること', (tester) async {
      // 店舗番号 0002 のアカウント（以前の「0011 で始まる」判定では、ホームへ飛ばされていた）
      when(() => repository.getMyStoreNumber('store-0002')).thenAnswer((_) async => '0002');

      await pumpMenu(
        tester,
        user: _userWith(id: 'store-0002', email: '0002@gmail.com'),
      );

      expect(find.text(menuMarker), findsOneWidget);
      expect(find.text(homeMarker), findsNothing);
    });

    testWidgets('メールが 0011 で始まっても、store_profiles に紐づかなければ、ホームへ進むこと', (tester) async {
      when(() => repository.getMyStoreNumber('user-0011')).thenAnswer((_) async => null);

      await pumpMenu(
        tester,
        user: _userWith(id: 'user-0011', email: '0011-member@example.com'),
      );

      expect(find.text(homeMarker), findsOneWidget);
      expect(find.text(menuMarker), findsNothing);
    });

    testWidgets('店舗かどうかの取得に失敗したときは、ホームへ進むこと', (tester) async {
      when(() => repository.getMyStoreNumber('user-1')).thenThrow(Exception('network error'));

      await pumpMenu(
        tester,
        user: _userWith(id: 'user-1', email: 'member@example.com'),
      );

      expect(find.text(homeMarker), findsOneWidget);
    });
  });

  group('ランチャー画面に留める指定（利用者側のホームから戻る操作）', () {
    testWidgets('一般ユーザーは、ホームへ進まず、すべての項目が並ぶランチャー画面に留まること', (tester) async {
      when(() => repository.getMyStoreNumber('user-1')).thenAnswer((_) async => null);

      await pumpMenu(
        tester,
        user: _userWith(id: 'user-1', email: 'member@example.com'),
        stayOnLauncher: true,
      );

      expect(find.text(homeMarker), findsNothing);
      expect(find.text(menuMarker), findsOneWidget);
      for (final label in userSideLabels) {
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('店舗かどうかの取得に失敗しても、ホームへ進まず、ランチャー画面に留まること', (tester) async {
      when(() => repository.getMyStoreNumber('user-1')).thenThrow(Exception('network error'));

      await pumpMenu(
        tester,
        user: _userWith(id: 'user-1', email: 'member@example.com'),
        stayOnLauncher: true,
      );

      expect(find.text(homeMarker), findsNothing);
      expect(find.text(menuMarker), findsOneWidget);
    });

    testWidgets('ランチャー画面の「Starbucks User Side」を押すと、ホームへ進めること', (tester) async {
      when(() => repository.getMyStoreNumber('user-1')).thenAnswer((_) async => null);
      await pumpMenu(
        tester,
        user: _userWith(id: 'user-1', email: 'member@example.com'),
        stayOnLauncher: true,
      );

      await tapRegion(tester, upper: true);
      await tester.pumpAndSettle();

      expect(find.text(homeMarker), findsOneWidget);
    });

    testWidgets('店舗アカウントは、指定があっても、店舗側の項目だけが並ぶこと', (tester) async {
      when(() => repository.getMyStoreNumber('store-0002')).thenAnswer((_) async => '0002');

      await pumpMenu(
        tester,
        user: _userWith(id: 'store-0002', email: '0002@gmail.com'),
        stayOnLauncher: true,
      );

      for (final label in userSideLabels) {
        expect(find.text(label), findsNothing);
      }
    });
  });
  group('ランチャー画面の領域のタップ', () {
    final loginMarker = 'ログイン画面の目印: ${StoreSideOrderList.routeName}';

    testWidgets('未ログインで押すと、注文一覧を挟まず、店舗側へ戻す指定つきでログイン画面へ進むこと', (tester) async {
      await pumpMenu(tester, user: null);

      await tapRegion(tester, upper: false);
      await tester.pumpAndSettle();

      expect(find.text(loginMarker), findsOneWidget);
      expect(find.text(ordersMarker), findsNothing);
    });

    testWidgets('ログイン画面で戻ると、ランチャー画面に戻ること（push で進むため）', (tester) async {
      final router = await pumpMenu(tester, user: null);
      await tapRegion(tester, upper: false);
      await tester.pumpAndSettle();
      expect(find.text(loginMarker), findsOneWidget);

      router.pop();
      await tester.pumpAndSettle();

      expect(find.text(loginMarker), findsNothing);
      // ランチャー画面（利用者側・店舗側の項目）に戻る
      expect(find.text(menuMarker), findsOneWidget);
      for (final label in userSideLabels) {
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('ログイン済みの店舗アカウントが押すと、ログイン画面を挟まず、注文一覧へ進むこと', (tester) async {
      when(() => authService.checkUserLoginStatus()).thenReturn('store-0002');
      when(() => repository.getMyStoreNumber('store-0002')).thenAnswer((_) async => '0002');
      await pumpMenu(
        tester,
        user: _userWith(id: 'store-0002', email: '0002@gmail.com'),
      );

      await tapRegion(tester, upper: false);
      await tester.pumpAndSettle();

      expect(find.text(ordersMarker), findsOneWidget);
      expect(find.textContaining('ログイン画面の目印'), findsNothing);
    });

    testWidgets('「店舗」以外の項目は、未ログインでも、1 回のタップでホームへ進むこと', (tester) async {
      await pumpMenu(tester, user: null);

      await tapRegion(tester, upper: true);
      await tester.pumpAndSettle();

      expect(find.text(homeMarker), findsOneWidget);
      expect(find.textContaining('ログイン画面の目印'), findsNothing);
    });

    testWidgets('領域が広がっている間に別の領域を押しても、最初に選んだ行き先だけへ進むこと', (tester) async {
      final router = await pumpMenu(tester, user: null);

      // 店舗側を選び、広がっている途中で、利用者側を押す
      await tapRegion(tester, upper: false);
      await tester.pump(const Duration(milliseconds: 100));
      await tapRegion(tester, upper: true);
      await tester.pumpAndSettle();

      expect(find.text(loginMarker), findsOneWidget);
      expect(find.text(homeMarker), findsNothing);
      // ログイン画面は 1 枚だけ（戻ると、ランチャー画面に戻る）
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text(menuMarker), findsOneWidget);
    });

    testWidgets('上寄りをタップすると、店舗側ではなく利用者側へ進むこと', (tester) async {
      await pumpMenu(tester, user: null);

      // 上寄りをタップすると、店舗側ではなく、利用者側（ホーム）へ進む
      await tapRegion(tester, upper: true);
      await tester.pumpAndSettle();

      expect(find.text(homeMarker), findsOneWidget);
      expect(find.text(loginMarker), findsNothing);
    });
  });
}
