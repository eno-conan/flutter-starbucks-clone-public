import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/cart.dart';
import 'package:testingapp/provider/order_settlement_provider.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/services/mobile_order_pay/order_settlement_service.dart';

class _MockOrderSettlementService extends Mock implements OrderSettlementService {}

/// 期待する挙動（Issue #1262）: 決済で注文がサーバーに拒否されたとき、点数の上限（ORD01）と
/// 回数の上限（54000）は理由を案内し、それ以外の失敗は一般的な失敗の表示のままにする。
void main() {
  late _MockOrderSettlementService settlement;
  late ProviderContainer container;

  setUp(() {
    settlement = _MockOrderSettlementService();
    container = ProviderContainer(
      overrides: [orderSettlementServiceProvider.overrideWithValue(settlement)],
    );
    addTearDown(container.dispose);
  });

  Future<OrderSettlementState> settleWith(Object error) async {
    when(
      () => settlement.processSettlement(
        cart: any(named: 'cart'),
        cartDetails: any(named: 'cartDetails'),
        totalAmountExcludingTax: any(named: 'totalAmountExcludingTax'),
        totalAmountIncludingTax: any(named: 'totalAmountIncludingTax'),
        nickname: any(named: 'nickname'),
      ),
    ).thenThrow(error);
    await container
        .read(orderSettlementProvider.notifier)
        .processSettlement(
          cart: Cart(userId: 'u1', storeNumber: '0001', usage: 1),
          cartDetails: const [],
          totalAmountExcludingTax: 500,
          totalAmountIncludingTax: 540,
        );
    return container.read(orderSettlementProvider);
  }

  setUpAll(() {
    registerFallbackValue(Cart(userId: 'u1', storeNumber: '0001', usage: 1));
  });

  group('OrderSettlementNotifier.processSettlement の失敗', () {
    test('ORD01（点数の上限）のとき、点数の案内を状態に入れること', () async {
      final state = await settleWith(const PostgrestException(message: '拒否', code: 'ORD01'));

      expect(state, isA<OrderSettlementError>());
      expect((state as OrderSettlementError).message, 'オーダーは10点まででお願いします。');
    });

    test('54000（回数の上限）のとき、回数の案内を状態に入れること', () async {
      final state = await settleWith(const PostgrestException(message: '拒否', code: '54000'));

      expect((state as OrderSettlementError).message, 'オーダーは、1時間で3回までです。');
    });

    test('22023 や想定外の失敗は、一般的な失敗の表示にすること', () async {
      final rejected = await settleWith(
        const PostgrestException(message: '金額が一致しません', code: '22023'),
      );
      expect((rejected as OrderSettlementError).message, '決済処理中にエラーが発生しました');

      final unexpected = await settleWith(Exception('想定外'));
      expect((unexpected as OrderSettlementError).message, '決済処理中にエラーが発生しました');
    });
  });
}
