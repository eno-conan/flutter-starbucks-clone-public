import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:testingapp/config/routes/main_routes.dart';
import 'package:testingapp/constants/provided_status.dart';
import 'package:testingapp/core/models/store_order.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/order_detail.dart';
import 'package:testingapp/screens/starbucks_store_side/setting/main.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/order_success_screen.dart';
import 'package:testingapp/shared/widgets/error_screen.dart';
import 'package:testingapp/shared/widgets/splash_screen.dart';

// ルート定義そのもの（path と builder の分岐）を検証するため、実際の MainRoutes.routes を使う。
// 開くのはシェル（ScaffoldWithCustomNavBar）の外にある最上位ルートだけで、
// シェルは描画されない。そのため Firebase の初期化は不要。
Future<void> _pumpRouter(WidgetTester tester, {required String location, Object? extra}) async {
  final router = GoRouter(
    initialLocation: location,
    initialExtra: extra,
    routes: MainRoutes.routes,
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(MaterialApp.router(routerConfig: router));
  await tester.pump();
}

void main() {
  group('MainRoutes', () {
    test('店舗側の設定画面とパスキー設定画面のルートが、最上位に定義されていること', () {
      final paths = MainRoutes.routes.whereType<GoRoute>().map((route) => route.path).toList();

      expect(paths, contains(StoreSideSetting.routeName));
      expect(paths, contains(StoreSideSetting.passkeyRouteName));
    });

    test('店舗側の注文の詳細のルートが、最上位に定義されていること', () {
      final paths = MainRoutes.routes.whereType<GoRoute>().map((route) => route.path).toList();

      expect(paths, contains(StoreSideOrderDetail.routeName));
    });

    group('店舗側の注文の詳細（extra 必須）', () {
      testWidgets('extra が無い・型が違うときは例外にならず ErrorScreen が表示されること', (tester) async {
        // Arrange & Act
        await _pumpRouter(
          tester,
          location: StoreSideOrderDetail.routeName,
          extra: <String, dynamic>{'order': 'not a StoreOrder'},
        );

        // Assert
        expect(tester.takeException(), isNull);
        expect(find.byType(ErrorScreen), findsOneWidget);
        expect(find.byType(StoreSideOrderDetail), findsNothing);
      });

      testWidgets('extra に StoreOrder があれば詳細が表示されること', (tester) async {
        // Arrange
        final order = StoreOrder(
          orderId: 'o1',
          storeNumber: '0011',
          storeName: 'テスト店',
          providedStatus: ProvidedStatus.pending,
          usage: 1,
          pickupNumber: 'A123',
          createdAt: DateTime(2026, 11, 1, 9, 5),
          items: [],
        );

        // Act
        await _pumpRouter(tester, location: StoreSideOrderDetail.routeName, extra: order);

        // Assert
        expect(find.byType(StoreSideOrderDetail), findsOneWidget);
        expect(find.byType(ErrorScreen), findsNothing);
      });
    });

    testWidgets('/splash を開くと SplashScreen が表示されること', (tester) async {
      // Arrange & Act
      await _pumpRouter(tester, location: SplashScreen.routeName);

      // Assert
      expect(find.byType(SplashScreen), findsOneWidget);
      expect(find.byType(ErrorScreen), findsNothing);
    });

    group('注文完了画面（extra 必須）', () {
      testWidgets('extra が無いときは例外にならず ErrorScreen が表示されること', (tester) async {
        // Arrange & Act
        await _pumpRouter(tester, location: OrderSuccessScreen.routeName);

        // Assert
        expect(tester.takeException(), isNull);
        expect(find.byType(ErrorScreen), findsOneWidget);
        expect(find.text('ホームに戻る'), findsOneWidget);
      });

      testWidgets('extra に store が無い・型が違うときも ErrorScreen が表示されること', (tester) async {
        // Arrange & Act
        await _pumpRouter(
          tester,
          location: OrderSuccessScreen.routeName,
          extra: <String, dynamic>{'store': 'not a MobileOrderCompletion'},
        );

        // Assert
        expect(tester.takeException(), isNull);
        expect(find.byType(ErrorScreen), findsOneWidget);
      });
    });
  });
}
