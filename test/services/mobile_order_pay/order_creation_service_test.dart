import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/order.dart';
import 'package:testingapp/data/repository/order.dart';
import 'package:testingapp/services/mobile_order_pay/order_creation_service.dart';

class _MockOrderRepository extends Mock implements OrderRepository {}

class _MockOrder extends Mock implements Order {}

/// 期待する挙動（Issue #1262）: サーバーが注文を拒否したとき、例外を包み直さず、
/// コード（SQLSTATE）つきの PostgrestException のまま呼び出し元へ渡す。
/// 画面が、点数の上限（ORD01）と回数の上限（54000）を見分けるために必要。
void main() {
  late _MockOrderRepository repository;
  late OrderService service;

  setUp(() {
    repository = _MockOrderRepository();
    service = OrderService(repository);
  });

  void stubCreateThrows(Object error) {
    when(
      () => repository.createOrderWithDetail(
        orderId: any(named: 'orderId'),
        storeNumber: any(named: 'storeNumber'),
        usage: any(named: 'usage'),
        orderType: any(named: 'orderType'),
        pickupNumber: any(named: 'pickupNumber'),
        priceWithoutTax: any(named: 'priceWithoutTax'),
        priceWithTax: any(named: 'priceWithTax'),
        taxRate: any(named: 'taxRate'),
        paymentMethod: any(named: 'paymentMethod'),
        orderDetails: any(named: 'orderDetails'),
      ),
    ).thenThrow(error);
  }

  Future<Map<String, dynamic>> create() => service.createOrderWithDetail(
    storeNumber: '0001',
    usage: 1,
    orderType: 1,
    pickupNumber: 'A1',
    priceWithoutTax: 500,
    priceWithTax: 540,
    taxRate: 8,
    paymentMethod: 'クレジットカード',
    orderDetails: const [],
  );

  group('OrderService.createOrderWithDetail', () {
    test('サーバーの拒否は、コードを保った PostgrestException のまま渡すこと', () async {
      stubCreateThrows(const PostgrestException(message: '拒否', code: 'ORD01'));

      await expectLater(
        create(),
        throwsA(isA<PostgrestException>().having((e) => e.code, 'code', 'ORD01')),
      );
    });

    test('Postgrest 以外の失敗は、従来どおり包み直すこと', () async {
      stubCreateThrows(StateError('想定外'));

      await expectLater(
        create(),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('Failed to create order'),
          ),
        ),
      );
    });

    test('成功したら結果をそのまま返し、注文ごとに別の注文IDを渡すこと', () async {
      final ids = <String>[];
      when(
        () => repository.createOrderWithDetail(
          orderId: any(named: 'orderId'),
          storeNumber: any(named: 'storeNumber'),
          usage: any(named: 'usage'),
          orderType: any(named: 'orderType'),
          pickupNumber: any(named: 'pickupNumber'),
          priceWithoutTax: any(named: 'priceWithoutTax'),
          priceWithTax: any(named: 'priceWithTax'),
          taxRate: any(named: 'taxRate'),
          paymentMethod: any(named: 'paymentMethod'),
          orderDetails: any(named: 'orderDetails'),
        ),
      ).thenAnswer((invocation) async {
        ids.add(invocation.namedArguments[#orderId] as String);
        return <String, dynamic>{'ok': true};
      });

      expect(await create(), <String, dynamic>{'ok': true});
      await create();

      expect(ids.toSet(), hasLength(2));
    });
  });

  group('OrderService.getOrderById', () {
    test('見つかった注文をそのまま返すこと', () async {
      final order = _MockOrder();
      when(() => repository.getOrderById('order-1')).thenAnswer((_) async => order);

      expect(await service.getOrderById('order-1'), same(order));
    });

    test('見つからなければ null を返すこと', () async {
      when(() => repository.getOrderById('order-1')).thenAnswer((_) async => null);

      expect(await service.getOrderById('order-1'), isNull);
      verify(() => repository.getOrderById('order-1')).called(1);
    });

    test('検索の失敗は、そのまま呼び出し元へ渡すこと', () async {
      final error = StateError('db');
      when(() => repository.getOrderById('order-1')).thenThrow(error);

      await expectLater(service.getOrderById('order-1'), throwsA(same(error)));
    });
  });
}
