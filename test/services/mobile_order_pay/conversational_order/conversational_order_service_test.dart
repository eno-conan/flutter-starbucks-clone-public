import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/constants/order_type.dart';
import 'package:testingapp/core/models/cart.dart';
import 'package:testingapp/core/models/cart_detail.dart';
import 'package:testingapp/core/models/conversational_order.dart';
import 'package:testingapp/core/models/product_detail.dart';
import 'package:testingapp/data/repository/cart.dart';
import 'package:testingapp/data/repository/order.dart';
import 'package:testingapp/data/repository/product.dart';
import 'package:testingapp/data/repository/store.dart';
import 'package:testingapp/services/auth_service.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/conversational_order_service.dart';

class _MockProductRepository extends Mock implements ProductRepository {}

class _MockStoreRepository extends Mock implements StoreRepository {}

class _MockCartRepository extends Mock implements CartRepository {}

class _MockOrderRepository extends Mock implements OrderRepository {}

class _MockAuthService extends Mock implements AuthService {}

class _FakeCart extends Fake implements Cart {}

class _FakeCartDetail extends Fake implements CartDetail {}

void main() {
  const userId = 'user-1';

  final cafeLatte = ProductDetail(
    id: 12,
    name: 'カフェラテ',
    description: '',
    temperatureTypeList: const ['HOT', 'ICE'],
    temperatureTypeIds: const [1, 2],
    sizeList: const ['Short', 'Tall', 'Grande', 'GG'],
    sizeIds: const [1, 2, 3, 4],
    price: const [400, 450, 500, 550],
  );

  // 全項目が揃った下書き（ICE / Grande / 2個 / 新宿店 / 持ち帰り）
  final readyDraft = OrderDraft(
    product: cafeLatte,
    temperatureTypeId: 2,
    temperatureName: 'ICE',
    sizeId: 3,
    sizeName: 'Grande',
    unitPrice: 500,
    quantity: 2,
    storeNumber: '0003',
    storeName: '東京新宿店',
    usage: OrderType.toGo,
  );

  late _MockProductRepository productRepository;
  late _MockStoreRepository storeRepository;
  late _MockCartRepository cartRepository;
  late _MockOrderRepository orderRepository;
  late _MockAuthService authService;
  late ConversationalOrderService service;

  setUpAll(() {
    registerFallbackValue(_FakeCart());
    registerFallbackValue(_FakeCartDetail());
  });

  setUp(() {
    productRepository = _MockProductRepository();
    storeRepository = _MockStoreRepository();
    cartRepository = _MockCartRepository();
    orderRepository = _MockOrderRepository();
    authService = _MockAuthService();
    service = ConversationalOrderService(
      productRepository,
      storeRepository,
      cartRepository,
      orderRepository,
      authService,
    );

    when(() => authService.getUserId()).thenReturn(userId);
    when(() => cartRepository.clearUserCart(any())).thenAnswer((_) async {});
    when(() => cartRepository.getUserCart(any())).thenAnswer((_) async => null);
    when(() => cartRepository.upsertCart(any())).thenAnswer((_) async {});
    when(() => cartRepository.getNextItemIndex(any())).thenAnswer((_) async => 1);
    when(() => cartRepository.insertCartDetail(any())).thenAnswer((_) async {});
  });

  group('ConversationalOrderService', () {
    group('applyDraftToCart', () {
      test('未完成の下書きはStateErrorで拒否し、カートにも注文にも書き込まないこと', () async {
        // Arrange
        const incompleteDraft = OrderDraft();

        // Act
        final result = service.applyDraftToCart(incompleteDraft, replaceExisting: false);

        // Assert
        await expectLater(result, throwsStateError);
        verifyZeroInteractions(cartRepository);
        verifyZeroInteractions(orderRepository);
      });

      test('追加の指定では既存カートを残して明細を1件追加し、注文は登録しないこと', () async {
        // Arrange（準備は setUp のスタブを使う）

        // Act
        await service.applyDraftToCart(readyDraft, replaceExisting: false);

        // Assert
        verifyNever(() => cartRepository.clearUserCart(any()));
        verify(() => cartRepository.insertCartDetail(any())).called(1);
        verifyZeroInteractions(orderRepository);
      });

      test('置き換えの指定では既存カートを空にしてから明細を追加し、注文は登録しないこと', () async {
        // Arrange（準備は setUp のスタブを使う）

        // Act
        await service.applyDraftToCart(readyDraft, replaceExisting: true);

        // Assert
        verifyInOrder([
          () => cartRepository.clearUserCart(userId),
          () => cartRepository.upsertCart(any()),
          () => cartRepository.insertCartDetail(any()),
        ]);
        verifyZeroInteractions(orderRepository);
      });
    });
  });
}
