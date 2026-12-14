import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/models/cart.dart';
import '../../../core/models/cart_detail.dart';
import '../../../core/models/store_mobile_order.dart';
import '../../../data/repository/cart.dart';

class CartService {
  CartService(this._supabase, this._cartRepository);
  final SupabaseClient _supabase;
  final CartRepository _cartRepository;

  Future<void> addToCartAndNavigate({required StoreMobileOrder store}) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      throw Exception('ユーザーが認証されていません');
    }

    final cart = Cart(userId: userId, storeNumber: store.storeNumber, usage: 1);
    await _cartRepository.upsertCart(cart);
  }

  /// ユーザーのカートを取得する。無ければ null。
  Future<Cart?> getUserCart(String userId) => _cartRepository.getUserCart(userId);

  /// カートに明細が 1 件以上あるか。
  Future<bool> hasCartDetails(String userId) => _cartRepository.hasCartDetails(userId);

  /// カートを作成または更新する。
  Future<void> upsertCart(Cart cart) => _cartRepository.upsertCart(cart);

  /// カートの明細をまとめて追加する。
  Future<void> insertCartDetails(List<CartDetail> cartDetails) =>
      _cartRepository.insertCartDetails(cartDetails);

  /// カートを空にする（概要・明細の両方）。
  Future<void> clearUserCart(String userId) => _cartRepository.clearUserCart(userId);
}
