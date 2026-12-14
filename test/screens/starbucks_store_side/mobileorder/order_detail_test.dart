import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/constants/provided_status.dart';
import 'package:testingapp/core/models/store_order.dart';
import 'package:testingapp/data/repository/store_order_repository.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/order_detail.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/widgets/order_status_badge.dart';

class _MockStoreOrderRepository extends Mock implements StoreOrderRepository {}

StoreOrder _order(ProvidedStatus status) => StoreOrder(
  orderId: 'order-1',
  storeNumber: '0011',
  storeName: 'テスト店',
  providedStatus: status,
  usage: 2,
  pickupNumber: 'A123',
  createdAt: DateTime(2026, 11, 1, 9, 5),
  items: [
    StoreOrderItem(
      detailId: 'd1',
      productName: 'ドリップコーヒー',
      temperatureType: 'HOT',
      sizeName: 'Tall',
      count: 2,
    ),
    StoreOrderItem(
      detailId: 'd2',
      productName: 'アイスラテ',
      temperatureType: 'ICE',
      sizeName: 'Grande',
      count: 1,
    ),
  ],
);

void main() {
  late _MockStoreOrderRepository repository;
  bool? popResult;
  var popped = false;

  setUpAll(() {
    registerFallbackValue(ProvidedStatus.pending);
  });

  setUp(() {
    repository = _MockStoreOrderRepository();
    popResult = null;
    popped = false;
    when(
      () => repository.updateProvidedStatus(
        any(),
        from: any(named: 'from'),
        to: any(named: 'to'),
      ),
    ).thenAnswer((_) async {});
  });

  /// 一覧の代わりの画面から詳細を push して開く（pop の戻り値を確かめるため）
  Future<void> pumpDetail(WidgetTester tester, StoreOrder order) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: TextButton(
              onPressed: () async {
                popResult = await context.push<bool>('/detail', extra: order);
                popped = true;
              },
              child: const Text('開く'),
            ),
          ),
        ),
        GoRoute(
          path: '/detail',
          builder: (context, state) => StoreSideOrderDetail(order: state.extra! as StoreOrder),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [storeOrderRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();
  }

  group('StoreSideOrderDetail の表示', () {
    testWidgets('受取番号・注文時刻・利用区分・状態バッジ・商品の一覧を出すこと', (tester) async {
      await pumpDetail(tester, _order(ProvidedStatus.pending));

      expect(find.text('A123'), findsOneWidget);
      expect(find.text('2026/11/1 09:05'), findsOneWidget);
      expect(find.text('持ち帰り'), findsOneWidget);
      expect(find.widgetWithText(OrderStatusBadge, '未受付'), findsOneWidget);
      expect(find.text('ドリップコーヒー'), findsOneWidget);
      expect(find.text('HOT / Tall'), findsOneWidget);
      expect(find.text('× 2'), findsOneWidget);
      expect(find.text('アイスラテ'), findsOneWidget);
      expect(find.text('ICE / Grande'), findsOneWidget);
      expect(find.text('× 1'), findsOneWidget);
    });

    testWidgets('未受付では「準備完了を通知」だけ、準備完了では「受取済にする」だけを出すこと', (tester) async {
      await pumpDetail(tester, _order(ProvidedStatus.pending));
      expect(find.text('準備完了を通知'), findsOneWidget);
      expect(find.text('受取済にする'), findsNothing);
    });

    testWidgets('準備完了では「受取済にする」を出し、「準備完了を通知」は出さないこと', (tester) async {
      await pumpDetail(tester, _order(ProvidedStatus.preparing));

      expect(find.text('受取済にする'), findsOneWidget);
      expect(find.text('準備完了を通知'), findsNothing);
    });

    testWidgets('受取済では操作ボタンを出さないこと', (tester) async {
      await pumpDetail(tester, _order(ProvidedStatus.provided));

      expect(find.text('受取済にする'), findsNothing);
      expect(find.text('準備完了を通知'), findsNothing);
    });

    testWidgets('戻る矢印を押すと、更新せずに閉じること', (tester) async {
      await pumpDetail(tester, _order(ProvidedStatus.pending));

      await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
      await tester.pumpAndSettle();

      expect(popped, isTrue);
      expect(popResult, isNull);
    });
  });

  group('StoreSideOrderDetail の操作', () {
    testWidgets('「準備完了を通知」で確認ダイアログを出し、OK で pending→preparing に更新して true で閉じること', (tester) async {
      await pumpDetail(tester, _order(ProvidedStatus.pending));

      await tester.tap(find.text('準備完了を通知'));
      await tester.pumpAndSettle();
      expect(find.text('準備完了を通知しますか？'), findsOneWidget);
      expect(find.text('お客様に通知が届きます。取り消せません。'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      verify(
        () => repository.updateProvidedStatus(
          'order-1',
          from: ProvidedStatus.pending,
          to: ProvidedStatus.preparing,
        ),
      ).called(1);
      expect(popped, isTrue);
      expect(popResult, isTrue);
    });

    testWidgets('「受取済にする」で確認ダイアログを出し、OK で preparing→provided に更新して true で閉じること', (tester) async {
      await pumpDetail(tester, _order(ProvidedStatus.preparing));

      await tester.tap(find.text('受取済にする'));
      await tester.pumpAndSettle();
      expect(find.text('受取済にしますか？'), findsOneWidget);
      expect(find.text('お客様に商品を渡しましたか？'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      verify(
        () => repository.updateProvidedStatus(
          'order-1',
          from: ProvidedStatus.preparing,
          to: ProvidedStatus.provided,
        ),
      ).called(1);
      expect(popResult, isTrue);
    });

    testWidgets('確認ダイアログでキャンセルすると、更新せず、詳細に留まること', (tester) async {
      await pumpDetail(tester, _order(ProvidedStatus.pending));

      await tester.tap(find.text('準備完了を通知'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();

      verifyNever(
        () => repository.updateProvidedStatus(
          any(),
          from: any(named: 'from'),
          to: any(named: 'to'),
        ),
      );
      expect(popped, isFalse);
      expect(find.text('準備完了を通知'), findsOneWidget);
    });

    testWidgets('更新に失敗したら、メッセージを出し、閉じずに詳細に留まり、再度押せること', (tester) async {
      when(
        () => repository.updateProvidedStatus(
          any(),
          from: any(named: 'from'),
          to: any(named: 'to'),
        ),
      ).thenThrow(StateError('更新できない'));
      await pumpDetail(tester, _order(ProvidedStatus.pending));

      await tester.tap(find.text('準備完了を通知'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(find.text('ステータスの更新に失敗しました。'), findsOneWidget);
      expect(popped, isFalse);
      final button = tester.widget<FilledButton>(find.widgetWithText(FilledButton, '準備完了を通知'));
      expect(button.onPressed, isNotNull);
    });

    testWidgets('処理中はボタンを無効にし、二重に送信しないこと', (tester) async {
      final completer = Completer<void>();
      when(
        () => repository.updateProvidedStatus(
          any(),
          from: any(named: 'from'),
          to: any(named: 'to'),
        ),
      ).thenAnswer((_) => completer.future);
      await pumpDetail(tester, _order(ProvidedStatus.pending));

      await tester.tap(find.text('準備完了を通知'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500)); // ダイアログが閉じ終わるまで

      final button = tester.widget<FilledButton>(find.widgetWithText(FilledButton, '準備完了を通知'));
      expect(button.onPressed, isNull);
      await tester.tap(find.text('準備完了を通知'), warnIfMissed: false);
      await tester.pump();
      expect(find.text('準備完了を通知しますか？'), findsNothing);

      completer.complete();
      await tester.pumpAndSettle();
      verify(
        () => repository.updateProvidedStatus(
          any(),
          from: any(named: 'from'),
          to: any(named: 'to'),
        ),
      ).called(1);
      expect(popResult, isTrue);
    });
  });
}
