import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/constants/order_type.dart';
import 'package:testingapp/core/models/conversational_order.dart';
import 'package:testingapp/core/models/mobile_order_history.dart';
import 'package:testingapp/core/models/store_mobile_order.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/order_entry_planner.dart';

void main() {
  MobileOrderHistoryItem item({
    required int productId,
    required String name,
    String temperature = 'ICE',
    String size = 'Grande',
    int count = 1,
  }) {
    return MobileOrderHistoryItem(
      productId: productId,
      productName: name,
      sizeId: 3,
      sizeName: size,
      temperatureTypeId: temperature == 'HOT' ? 1 : 2,
      temperatureTypeName: temperature,
      count: count,
      subtotalWithoutTax: 500 * count,
    );
  }

  MobileOrderHistory order({
    required int day,
    required List<MobileOrderHistoryItem> items,
    String storeNumber = '0003',
  }) {
    return MobileOrderHistory(
      orderId: 'order-$day',
      usage: 2,
      createdAt: DateTime.utc(2026, 10, day),
      storeNumber: storeNumber,
      storeName: '店舗$storeNumber',
      storeAddress: '',
      pickupNumber: '$day',
      priceWithoutTax: 500,
      priceWithTax: 540,
      paymentMethod: 'card',
      items: items,
    );
  }

  StoreMobileOrder store(String number, {double? distance}) {
    return StoreMobileOrder(storeNumber: number, storeName: '店舗$number', distance: distance);
  }

  group('OrderEntryPlanner', () {
    group('recentOrders', () {
      test('履歴が無ければ候補を返さないこと', () {
        expect(OrderEntryPlanner.recentOrders(const []), isEmpty);
      });

      test('新しい順に最大3件を返すこと', () {
        // Arrange
        final history = [
          for (var day = 1; day <= 4; day++)
            order(
              day: day,
              items: [item(productId: day, name: '商品$day')],
            ),
        ];

        // Act
        final options = OrderEntryPlanner.recentOrders(history);

        // Assert
        expect(options.map((o) => o.proposal.productQuery), ['商品4', '商品3', '商品2']);
      });

      test('商品・温度・サイズ・数量が同じ注文は1件にまとめること', () {
        // Arrange
        final history = [
          order(day: 1, items: [item(productId: 12, name: 'カフェラテ')]),
          order(day: 2, items: [item(productId: 12, name: 'カフェラテ')]),
          order(
            day: 3,
            items: [item(productId: 2, name: '抹茶ラテ', temperature: 'HOT')],
          ),
        ];

        // Act
        final options = OrderEntryPlanner.recentOrders(history);

        // Assert
        expect(options.map((o) => o.proposal.productQuery), ['抹茶ラテ', 'カフェラテ']);
      });

      test('複数商品の注文は候補にしないこと', () {
        // Arrange
        final history = [
          order(
            day: 1,
            items: [
              item(productId: 12, name: 'カフェラテ'),
              item(productId: 2, name: '抹茶ラテ'),
            ],
          ),
        ];

        // Act & Assert
        expect(OrderEntryPlanner.recentOrders(history), isEmpty);
      });

      test('変更案に商品・温度・サイズ・数量を含み、店舗と利用方法は含めないこと', () {
        // Arrange
        final history = [
          order(
            day: 1,
            items: [item(productId: 12, name: 'カフェラテ', temperature: 'HOT', count: 2)],
          ),
        ];

        // Act
        final proposal = OrderEntryPlanner.recentOrders(history).single.proposal;

        // Assert
        expect(proposal.productQuery, 'カフェラテ');
        expect(proposal.temperature, TemperatureHint.hot);
        expect(proposal.sizeName, 'Grande');
        expect(proposal.quantity, 2);
        expect(proposal.storeQuery, isNull);
        expect(proposal.usage, isNull);
      });

      test('表示文言に数量が2以上のときだけ個数を添えること', () {
        // Arrange
        final history = [
          order(day: 1, items: [item(productId: 12, name: 'カフェラテ')]),
          order(
            day: 2,
            items: [item(productId: 2, name: '抹茶ラテ', temperature: 'HOT', count: 2)],
          ),
        ];

        // Act
        final labels = OrderEntryPlanner.recentOrders(history).map((o) => o.label);

        // Assert
        expect(labels, ['抹茶ラテ HOT Grande ×2', 'カフェラテ ICE Grande']);
      });
    });

    group('storeChoices', () {
      bool canOrderAll(StoreMobileOrder _) => true;

      test('選択中、前回の店舗、近い店舗の順に、出た理由つきで返すこと', () {
        // Arrange
        final stores = [
          store('0001', distance: 0.3),
          store('0002', distance: 1.2),
          store('0003'),
          store('0004'),
        ];
        final history = [
          order(day: 1, items: [item(productId: 12, name: 'カフェラテ')]),
        ];

        // Act
        final choices = OrderEntryPlanner.storeChoices(
          stores: stores,
          history: history,
          canOrder: canOrderAll,
          selectedStore: store('0004'),
        );

        // Assert
        expect(choices.map((c) => (c.store.storeNumber, c.reason)), [
          ('0004', StoreChoiceReason.selected),
          ('0003', StoreChoiceReason.lastOrdered),
          ('0001', StoreChoiceReason.nearby),
          ('0002', StoreChoiceReason.nearby),
        ]);
        expect(choices.first.label, '店舗0004（選択中）');
      });

      test('お気に入りの店舗を、前回の店舗の後・近い店舗の前に出すこと', () {
        // Arrange
        final stores = [store('0001', distance: 0.3), store('0002'), store('0003')];
        final history = [
          order(day: 1, items: [item(productId: 12, name: 'カフェラテ')]),
        ];

        // Act
        final choices = OrderEntryPlanner.storeChoices(
          stores: stores,
          history: history,
          canOrder: canOrderAll,
          favoriteStoreNumbers: const {'0002'},
        );

        // Assert
        expect(choices.map((c) => (c.store.storeNumber, c.reason)), [
          ('0003', StoreChoiceReason.lastOrdered),
          ('0002', StoreChoiceReason.favorite),
          ('0001', StoreChoiceReason.nearby),
        ]);
      });

      test('同じ店舗は1回だけ、最初に出た理由で返すこと', () {
        // Arrange
        final stores = [store('0001', distance: 0.3)];
        final history = [
          order(
            day: 1,
            items: [item(productId: 12, name: 'カフェラテ')],
            storeNumber: '0001',
          ),
        ];

        // Act
        final choices = OrderEntryPlanner.storeChoices(
          stores: stores,
          history: history,
          canOrder: canOrderAll,
          selectedStore: store('0001'),
        );

        // Assert
        expect(choices, hasLength(1));
        expect(choices.single.reason, StoreChoiceReason.selected);
      });

      test('注文を受けられない店舗は出さないこと', () {
        // Arrange
        final stores = [store('0001', distance: 0.3), store('0002', distance: 1.2)];

        // Act
        final choices = OrderEntryPlanner.storeChoices(
          stores: stores,
          history: const [],
          canOrder: (s) => s.storeNumber != '0001',
        );

        // Assert
        expect(choices.map((c) => c.store.storeNumber), ['0002']);
      });

      test('現在の店舗一覧に無い店舗は、選択中や前回の店舗でも出さないこと', () {
        // Arrange
        final stores = [store('0001', distance: 0.3)];
        final history = [
          order(
            day: 1,
            items: [item(productId: 12, name: 'カフェラテ')],
            storeNumber: '0999',
          ),
        ];

        // Act
        final choices = OrderEntryPlanner.storeChoices(
          stores: stores,
          history: history,
          canOrder: canOrderAll,
          selectedStore: store('0998'),
        );

        // Assert
        expect(choices.map((c) => c.store.storeNumber), ['0001']);
      });

      test('距離が不明な店舗は近い店舗として出さないこと', () {
        // Arrange
        final stores = [store('0001'), store('0002', distance: 0)];

        // Act
        final choices = OrderEntryPlanner.storeChoices(
          stores: stores,
          history: const [],
          canOrder: canOrderAll,
        );

        // Assert
        expect(choices, isEmpty);
      });

      test('最大件数を超えないこと', () {
        // Arrange
        final stores = [for (var i = 1; i <= 10; i++) store('000$i', distance: i.toDouble())];

        // Act
        final choices = OrderEntryPlanner.storeChoices(
          stores: stores,
          history: const [],
          canOrder: canOrderAll,
        );

        // Assert
        expect(choices, hasLength(OrderEntryPlanner.maxStoreChoices));
        expect(choices.first.store.storeNumber, '0001');
      });
    });

    group('productChoices', () {
      test('履歴が無ければ候補を返さないこと', () {
        expect(OrderEntryPlanner.productChoices(const []), isEmpty);
      });

      test('注文回数の多い順に最大3件を返すこと', () {
        // Arrange
        final history = [
          order(day: 1, items: [item(productId: 1, name: '商品1')]),
          order(day: 2, items: [item(productId: 2, name: '商品2')]),
          order(day: 3, items: [item(productId: 2, name: '商品2')]),
          order(day: 4, items: [item(productId: 3, name: '商品3')]),
          order(day: 5, items: [item(productId: 4, name: '商品4')]),
          order(day: 6, items: [item(productId: 2, name: '商品2')]),
        ];

        // Act
        final names = OrderEntryPlanner.productChoices(history);

        // Assert: 商品2（3回）が先頭。残りは1回ずつなので直近の商品が先
        expect(names, ['商品2', '商品4', '商品3']);
      });

      test('同じ商品は温度やサイズが違っても1件にまとめ、複数商品の注文も数えること', () {
        // Arrange
        final history = [
          order(
            day: 1,
            items: [
              item(productId: 1, name: 'カフェラテ'),
              item(productId: 2, name: 'ドリップコーヒー'),
            ],
          ),
          order(
            day: 2,
            items: [item(productId: 1, name: 'カフェラテ', temperature: 'HOT', size: 'Tall')],
          ),
        ];

        // Act
        final names = OrderEntryPlanner.productChoices(history);

        // Assert
        expect(names, ['カフェラテ', 'ドリップコーヒー']);
      });
    });

    group('distanceKm / sortedByDistance / formatDistance', () {
      // 東京駅
      const originLat = 35.681236;
      const originLon = 139.767125;

      StoreMobileOrder located(String number, double latitude, double longitude) {
        return StoreMobileOrder(
          storeNumber: number,
          storeName: '店舗$number',
          latitude: latitude,
          longitude: longitude,
        );
      }

      test('東京駅と新宿駅の距離がおよそ6.9kmになること', () {
        // Act
        final km = OrderEntryPlanner.distanceKm(originLat, originLon, 35.689487, 139.691711);

        // Assert
        expect(km, closeTo(6.9, 0.2));
      });

      test('同じ地点の距離は0になること', () {
        expect(OrderEntryPlanner.distanceKm(originLat, originLon, originLat, originLon), 0);
      });

      test('近い順に並べて距離を付け、座標が不明な店舗は最後に元の順序で並べること', () {
        // Arrange
        final stores = [
          store('0001'),
          located('0002', 35.689487, 139.691711), // 新宿（約6.9km）
          store('0003'),
          located('0004', 35.680300, 139.768500), // 東京駅の近く（約0.15km）
        ];

        // Act
        final sorted = OrderEntryPlanner.sortedByDistance(
          stores,
          latitude: originLat,
          longitude: originLon,
        );

        // Assert
        expect(sorted.map((s) => s.storeNumber), ['0004', '0002', '0001', '0003']);
        expect(sorted[0].distance, closeTo(0.15, 0.05));
        expect(sorted[1].distance, closeTo(6.9, 0.2));
        expect(sorted[2].distance, isNull);
      });

      test('1km未満はメートル、それ以上はキロメートルで表示し、不明なときは null になること', () {
        expect(OrderEntryPlanner.formatDistance(0.347), '約350m');
        expect(OrderEntryPlanner.formatDistance(0.05), '約50m');
        expect(OrderEntryPlanner.formatDistance(1.26), '約1.3km');
        expect(OrderEntryPlanner.formatDistance(0), isNull);
        expect(OrderEntryPlanner.formatDistance(null), isNull);
      });

      test('店舗の選択肢の文言に、距離が分かれば距離が付くこと', () {
        // Arrange
        final nearStore = StoreMobileOrder(
          storeNumber: '0001',
          storeName: '店舗0001',
          distance: 0.347,
        );

        // Act
        final choice = StoreChoice(store: nearStore, reason: StoreChoiceReason.nearby);

        // Assert
        expect(choice.label, '店舗0001（近い店舗・約350m）');
      });
    });

    group('usageChoices', () {
      test('履歴が無ければ店内、お持ち帰りの順にすること', () {
        expect(OrderEntryPlanner.usageChoices(const []), [OrderType.insideStore, OrderType.toGo]);
      });

      test('前回がお持ち帰りなら、お持ち帰りを先頭にすること', () {
        // order() の usage は 2（お持ち帰り）
        final history = [
          order(day: 1, items: [item(productId: 12, name: 'カフェラテ')]),
        ];

        expect(OrderEntryPlanner.usageChoices(history), [OrderType.toGo, OrderType.insideStore]);
      });
    });
  });
}
