import 'package:supabase_flutter/supabase_flutter.dart';

import '../../constants/provided_status.dart';
import '../../constants/supabase_buckets.dart';
import '../../constants/supabase_rpcs.dart';
import '../../constants/supabase_tables.dart';
import '../../core/models/awaiting_pickup_mobileorder.dart';
import '../../core/models/cart_detail.dart';
import '../../core/models/mobile_order_history.dart';
import '../../core/models/order.dart';
import '../../core/models/order_detail.dart';

///注文テーブルのDB操作
class OrderRepository {
  OrderRepository(this._supabase);
  final SupabaseClient _supabase;

  /// 注文と注文詳細を一括登録する（RPC経由、トランザクション使用）
  Future<Map<String, dynamic>> createOrderWithDetail({
    required String orderId,
    required String storeNumber,
    required int usage,
    required int orderType,
    required String pickupNumber,
    required int priceWithoutTax,
    required int priceWithTax,
    required int taxRate,
    required String paymentMethod,
    required List<OrderDetailItem> orderDetails,
  }) async {
    return _supabase.rpc(
      Rpcs.createOrderWithDetails,
      params: {
        'p_order_id': orderId,
        'p_store_number': storeNumber,
        'p_usage': usage,
        'p_order_type': orderType,
        'p_pickup_number': pickupNumber,
        'p_price_without_tax': priceWithoutTax,
        'p_price_with_tax': priceWithTax,
        'p_tax_rate': taxRate,
        'p_payment_method': paymentMethod,
        'p_order_details': orderDetails.map((detail) => detail.toJson()).toList(),
      },
    );
  }

  /// 特定の注文IDの詳細を取得
  Future<Order?> getOrderById(String orderId) async {
    final response = await _supabase
        .from(Tables.orders)
        .select()
        .eq('order_id', orderId)
        .maybeSingle();

    if (response == null) {
      return null;
    }

    return Order.fromJson(response);
  }

  /// ユーザーの注文一覧を取得（RPC経由）
  Future<List<MobileOrderHistory>> getUserOrders(String userId) async {
    final response = await _supabase.rpc<List<Map<String, dynamic>>>(
      Rpcs.getUserOrders,
      params: {'p_user_id': userId},
    );
    return (response as List)
        .map((item) => MobileOrderHistory.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  /// 受取待ちの最新注文を取得（ホーム画面用）
  ///
  /// 未ログインでは問い合わせず null を返す。ログイン中のユーザー自身の注文だけに絞る
  /// （RLS だけに頼ると、店舗アカウントに担当店舗の他人の注文が返る。#1303）。
  Future<AwaitingPickupOrder?> getLatestAwaitingOrder() async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      return null;
    }

    final response = await _supabase
        .from(Tables.orders)
        .select('''
          pickup_number,
          created_at,
          stores(store_name)
        ''')
        .eq('user_id', userId)
        .eq('provided_status', ProvidedStatus.pending.statusValue)
        .order('created_at', ascending: false)
        .limit(1);

    if (response.isEmpty) {
      return null;
    }

    return AwaitingPickupOrder.fromJson(response.first);
  }

  /// カート情報を店舗情報付きで取得（RPC経由）
  Future<Map<String, dynamic>?> getCartWithStore(String userId) async {
    final response =
        await _supabase.rpc<List<Map<String, dynamic>>>(
              Rpcs.getCartWithStore,
              params: {'p_user_id': userId},
            )
            as List<dynamic>?;

    if (response == null || response.isEmpty) {
      return null;
    }

    return response.first as Map<String, dynamic>;
  }

  /// カート詳細情報を取得（RPC経由）
  Future<List<CartDetail>> getCartDetails(String userId) async {
    final response = await _supabase.rpc<List<Map<String, dynamic>>>(
      Rpcs.getCartDetails,
      params: {'input_user_id': userId},
    );
    return (response as List).map((item) {
      final json = item as Map<String, dynamic>;
      final imagePath = json['product_image_path'] as String?;
      // 商品一覧（ProductRepository）と同じく、Storage の公開URLに変換して渡す
      final imageUrl = (imagePath == null || imagePath.isEmpty)
          ? null
          : _supabase.storage.from(Buckets.starbucks).getPublicUrl(imagePath);
      return CartDetail.fromJson({...json, 'image_url': imageUrl});
    }).toList();
  }

  /// 待機中の注文を取得（ピックアップ待ちの注文）
  Future<List<Order>> getAwaitingPickupOrders(String userId) async {
    final response = await _supabase
        .from(Tables.orders)
        .select()
        .eq('user_id', userId)
        .inFilter('provided_status', ProvidedStatusHelper.awaitingPickupValues)
        .order('order_date', ascending: false);

    final List<dynamic> data = response as List<dynamic>;
    return data.map((json) => Order.fromJson(json as Map<String, dynamic>)).toList();
  }

  // /// 店舗の注文一覧を取得（店舗側で使用）
  // Future<List<Order>> getStoreOrders(String storeNumber) async {
  //   final response = await _supabase.rpc(
  //     Rpcs.getStoreOrderList,
  //     params: {'p_store_number': storeNumber},
  //   );

  //   final List<dynamic> data = response as List<dynamic>;
  //   return data
  //       .map((json) => Order.fromJson(json as Map<String, dynamic>))
  //       .toList();
  // }
}
