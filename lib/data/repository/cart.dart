import 'package:supabase_flutter/supabase_flutter.dart';
import '../../constants/supabase_rpcs.dart';
import '../../constants/supabase_tables.dart';
import '../../core/models/cart.dart';
import '../../core/models/cart_detail.dart';

///cartテーブルのDB操作
class CartRepository {
  CartRepository(this._supabase);
  final SupabaseClient _supabase;

  // カートの取得
  Future<Cart?> getUserCart(String userId) async {
    final response = await _supabase
        .from(Tables.carts)
        .select()
        .eq('user_id', userId)
        .maybeSingle(); // single() の代わりに maybeSingle() を使用

    if (response == null) {
      return null; // レコードが存在しない場合
    }

    return Cart.fromJson(response);
  }

  /// ドライブスルーステータスの取得
  Future<bool> isStoreDriveThruAvailable(String userId) async {
    final response = await _supabase.rpc<List<Map<String, dynamic>>>(
      Rpcs.getSelectStoreDriveThruStatus,
      params: {'p_user_id': userId},
    );
    if (response.isNotEmpty) {
      final data = response.first;
      return data['is_drive_thru_available'] == true;
    }
    return false;
  }

  // カートの更新（upsert操作）
  Future<void> upsertCart(Cart cart) async {
    await _supabase.from(Tables.carts).upsert(cart.toJson()).select().single();
  }

  /// カート全体を空にする（概要テーブルと詳細テーブル両方を削除）
  Future<void> clearUserCart(String userId) async {
    await Future.wait([
      _supabase.from(Tables.cartsDetail).delete().eq('user_id', userId),
      _supabase.from(Tables.carts).delete().eq('user_id', userId),
    ]);
  }

  /// カート詳細リストを挿入（複数の商品を一度に挿入）
  Future<void> insertCartDetails(List<CartDetail> cartDetails) async {
    final cartDetailMaps = cartDetails.map((detail) => detail.toJson()).toList();
    await _supabase.from(Tables.cartsDetail).insert(cartDetailMaps);
  }

  /// ユーザーIDに基づくカート詳細リストの存在確認
  Future<bool> hasCartDetails(String userId) async {
    final response = await _supabase
        .from(Tables.cartsDetail)
        .select('user_id')
        .eq('user_id', userId)
        .limit(1);
    return response.isNotEmpty;
  }

  /// カート詳細の全件取得
  Future<List<Map<String, dynamic>>> getAllCartDetails() async {
    return _supabase.from(Tables.cartsDetail).select();
  }

  /// カート内の商品の合計点数（各行の count の和）を取得
  Future<int> getTotalItemCount(String userId) async {
    final response = await _supabase.from(Tables.cartsDetail).select('count').eq('user_id', userId);
    return response.fold<int>(0, (sum, row) => sum + ((row['count'] as int?) ?? 0));
  }

  /// 次に採番する item_index を取得
  ///
  /// (user_id, item_index) が主キーのため、件数ではなく最大値+1で採番する。
  /// 件数で採番すると、途中の商品を削除した後の追加で主キーが重複する。
  Future<int> getNextItemIndex(String userId) async {
    final response = await _supabase
        .from(Tables.cartsDetail)
        .select('item_index')
        .eq('user_id', userId)
        .order('item_index', ascending: false)
        .limit(1);
    if (response.isEmpty) {
      return 0;
    }
    final maxIndex = response.first['item_index'] as int?;
    return maxIndex == null ? 0 : maxIndex + 1;
  }

  /// カート詳細に商品を追加
  Future<void> insertCartDetail(CartDetail cartDetail) async {
    await _supabase.from(Tables.cartsDetail).insert(cartDetail.toJson()).select().maybeSingle();
  }

  /// カート詳細から商品を削除
  Future<void> deleteCartDetail(String userId, int itemIndex) async {
    await _supabase
        .from(Tables.cartsDetail)
        .delete()
        .eq('user_id', userId)
        .eq('item_index', itemIndex);
  }
}
