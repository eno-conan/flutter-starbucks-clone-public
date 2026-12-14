import 'dart:async';

import '../../../constants/order_type.dart';
import '../../../core/models/cart.dart';
import '../../../core/models/cart_detail.dart';
import '../../../core/models/conversational_order.dart';
import '../../../core/models/mobile_order_history.dart';
import '../../../core/models/product_detail.dart';
import '../../../core/models/store_mobile_order.dart';
import '../../../core/services/logger_service.dart';
import '../../../data/repository/cart.dart';
import '../../../data/repository/order.dart';
import '../../../data/repository/product.dart';
import '../../../data/repository/store.dart';
import '../../auth_service.dart';

/// 店舗の選択肢の元になるデータ
class StoreCandidates {
  const StoreCandidates({required this.stores, required this.favoriteStoreNumbers});

  /// 注文できる可能性のある全店舗（住所・座標・営業時間つき。距離は含まない）
  final List<StoreMobileOrder> stores;

  /// お気に入り店舗の番号
  final Set<String> favoriteStoreNumbers;
}

/// 会話注文のデータアクセス
///
/// カタログの取得と、確認済みの下書きを既存カートへ反映する処理を担う。
/// 反映後の金額計算・注文確定は既存の注文確認画面（tab_order/order.dart）の処理を使う。
class ConversationalOrderService {
  ConversationalOrderService(
    this._productRepository,
    this._storeRepository,
    this._cartRepository,
    this._orderRepository,
    this._authService,
  );

  final ProductRepository _productRepository;
  final StoreRepository _storeRepository;
  final CartRepository _cartRepository;
  final OrderRepository _orderRepository;
  final AuthService _authService;

  /// 照合に使う商品・店舗の一覧を取得する
  Future<OrderCatalog> loadCatalog() async {
    final (products, stores) = await (
      _productRepository.getProducts(),
      _storeRepository.getAllStores(),
    ).wait;

    return OrderCatalog(
      products: [
        for (final product in products)
          CatalogProduct(id: product.id, name: product.name, category: product.category),
      ],
      stores: [
        for (final store in stores)
          if (store['store_number'] is String && store['store_name'] is String)
            CatalogStore(
              storeNumber: store['store_number'] as String,
              storeName: store['store_name'] as String,
            ),
      ],
    );
  }

  /// 利用者の注文履歴を取得する（並び順は保証しない）
  Future<List<MobileOrderHistory>> loadOrderHistory() {
    return _orderRepository.getUserOrders(_authService.getUserId());
  }

  /// 店舗の選択肢の元になるデータを取得する
  ///
  /// 全店舗は住所・座標・営業時間つきで返す（現在地からの距離は含まない）。
  /// お気に入りの取得に失敗しても、全店舗の一覧は返す。
  Future<StoreCandidates> loadStoreCandidates() async {
    final allStores = await _storeRepository.getAllStores();

    var favorites = const <StoreMobileOrder>[];
    try {
      favorites = await _storeRepository.getFavoriteStores();
    } catch (error) {
      LoggerService.warn('会話注文: お気に入り店舗の取得に失敗しました', error);
    }

    return StoreCandidates(
      stores: [
        for (final store in allStores)
          if (store['store_number'] is String && store['store_name'] is String) _toStore(store),
      ],
      favoriteStoreNumbers: {for (final store in favorites) store.storeNumber},
    );
  }

  // 店舗の行を、住所・座標・営業時間つきの店舗に変換する（形式が想定外なら番号と名前だけにする）
  StoreMobileOrder _toStore(Map<String, dynamic> row) {
    try {
      return StoreMobileOrder.fromJson(row);
    } catch (error) {
      LoggerService.warn('会話注文: 店舗情報の変換に失敗しました: ${row['store_number']}', error);
      return StoreMobileOrder(
        storeNumber: row['store_number'] as String,
        storeName: row['store_name'] as String,
      );
    }
  }

  /// 今その店舗で注文を始められるか
  ///
  /// 営業時間が分かる店舗だけ、営業時間内かつ閉店15分前より前であることを確かめる。
  /// 営業時間が不明な店舗は、注文確認時の既存の検証（OrderValidationService）に任せる。
  bool canOrderAt(StoreMobileOrder store) {
    final closingTime = store.closingTime;
    if (store.openingTime == null || closingTime == null) {
      return true;
    }
    return store.isAvailableForOrder &&
        !_storeRepository.isWithin15MinutesBeforeClosing(closingTime);
  }

  /// 商品詳細を取得する（販売停止・取得失敗時は null）
  Future<ProductDetail?> loadProductDetail(int productId) async {
    try {
      final response = await _productRepository.getProductDetailById(productId);
      return ProductDetail.fromJson(response);
    } catch (error) {
      LoggerService.warn('会話注文: 商品詳細の取得に失敗しました: productId=$productId', error);
      return null;
    }
  }

  /// カート内の商品の合計点数
  Future<int> cartItemCount() async {
    return _cartRepository.getTotalItemCount(_authService.getUserId());
  }

  /// 確認済みの下書きをカートへ反映する
  ///
  /// [replaceExisting] が true の場合は既存カートを空にしてから反映する。
  /// false の場合は既存の商品を残し、店舗・利用方法は下書きの内容で更新する。
  Future<void> applyDraftToCart(OrderDraft draft, {required bool replaceExisting}) async {
    if (!draft.isReady) {
      throw StateError('注文内容が確定していません: ${draft.missingFields}');
    }
    final userId = _authService.getUserId();
    LoggerService.info(
      '会話注文: カート反映開始 productId=${draft.productId}, replaceExisting=$replaceExisting',
    );

    if (replaceExisting) {
      await _cartRepository.clearUserCart(userId);
    }

    // 既存カートがあれば支払方法などを引き継ぐ
    final currentCart = replaceExisting ? null : await _cartRepository.getUserCart(userId);
    final cart =
        currentCart?.copyWith(storeNumber: draft.storeNumber, usage: draft.usage!.typeValue) ??
        Cart(userId: userId, storeNumber: draft.storeNumber!, usage: draft.usage!.typeValue);
    await _cartRepository.upsertCart(cart);

    final itemIndex = await _cartRepository.getNextItemIndex(userId);
    await _cartRepository.insertCartDetail(
      CartDetail(
        userId: userId,
        itemIndex: itemIndex,
        productId: draft.productId!,
        temperatureTypeId: draft.temperatureTypeId!,
        sizeId: draft.sizeId!,
        count: draft.quantity,
        subtotalWithoutTax: draft.subtotalWithoutTax!,
      ),
    );
    LoggerService.info('会話注文: カート反映完了 itemIndex=$itemIndex');
  }
}
