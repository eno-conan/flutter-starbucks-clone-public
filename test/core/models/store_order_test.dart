import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/constants/provided_status.dart';
import 'package:testingapp/core/models/store_order.dart';

Map<String, dynamic> _row({
  String orderId = 'o1',
  String? status = 'pending',
  Object? createdAt = '2026-11-01T03:05:00Z',
  int usage = 1,
  String detailId = 'd1',
  String productName = 'ラテ',
  int count = 1,
}) => {
  'order_id': orderId,
  'store_number': '0011',
  'store_name': 'テスト店',
  'usage': usage,
  'pickup_number': 'A123',
  'provided_status': status,
  'created_at': createdAt,
  'detail_id': detailId,
  'product_name': productName,
  'temperature_type': 'HOT',
  'size_name': 'Tall',
  'count': count,
};

void main() {
  group('StoreOrder.fromJsonList', () {
    test('状態と注文時刻を読み取り、時刻は同じ瞬間を指すこと', () {
      final orders = StoreOrder.fromJsonList([_row(status: 'preparing')]);

      expect(orders, hasLength(1));
      expect(orders.single.providedStatus, ProvidedStatus.preparing);
      expect(orders.single.createdAt.isAtSameMomentAs(DateTime.utc(2026, 11, 1, 3, 5)), isTrue);
    });

    test('同じ注文の複数の明細を 1 件にまとめ、点数を合計すること', () {
      final orders = StoreOrder.fromJsonList([
        _row(count: 2),
        _row(detailId: 'd2', productName: 'モカ', count: 3),
      ]);

      expect(orders, hasLength(1));
      expect(orders.single.items.map((i) => i.productName), ['ラテ', 'モカ']);
      expect(orders.single.totalItemCount, 5);
    });

    test('異なる注文は別々に返し、入力の順序（古い順）を保つこと', () {
      final orders = StoreOrder.fromJsonList([_row(), _row(orderId: 'o2')]);

      expect(orders.map((o) => o.orderId), ['o1', 'o2']);
    });

    test('不明な状態の注文は、明細ごと除外すること', () {
      final orders = StoreOrder.fromJsonList([
        _row(orderId: 'bad', status: 'weird'),
        _row(orderId: 'bad', status: 'weird', detailId: 'd2'),
        _row(orderId: 'ok'),
      ]);

      expect(orders.map((o) => o.orderId), ['ok']);
    });

    test('状態が null・注文時刻が読めない注文は除外すること', () {
      final orders = StoreOrder.fromJsonList([
        _row(orderId: 'a', status: null),
        _row(orderId: 'b', createdAt: 'not a date'),
        _row(orderId: 'c', createdAt: null),
      ]);

      expect(orders, isEmpty);
    });
  });

  group('利用区分の表示名', () {
    test('1 は店内、2 は持ち帰り、3 はドライブスルー、不明は「-」', () {
      expect(StoreOrder.usageLabelOf(1), '店内');
      expect(StoreOrder.usageLabelOf(2), '持ち帰り');
      expect(StoreOrder.usageLabelOf(3), 'ドライブスルー');
      expect(StoreOrder.usageLabelOf(9), '-');
    });

    test('パースした注文の usageLabel が利用区分に対応すること', () {
      final orders = StoreOrder.fromJsonList([_row(usage: 3)]);

      expect(orders.single.usageLabel, 'ドライブスルー');
    });
  });
}
