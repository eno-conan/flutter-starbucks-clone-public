import 'package:supabase_flutter/supabase_flutter.dart';

import '../../constants/supabase_rpcs.dart';
import '../../constants/supabase_tables.dart';

/// star_acquisitionsテーブルのDB操作
class StarAcquisitionRepository {
  StarAcquisitionRepository(this._supabase);
  final SupabaseClient _supabase;

  /// スター獲得データを挿入する（RPC経由）
  ///
  /// スター数・カテゴリはサーバー側が決めるため、ユーザーIDと注文IDだけを送る。
  Future<void> insertStarAcquisition({required String userId, required String orderId}) async {
    await _supabase.rpc<void>(
      Rpcs.handleStarAcquisition,
      params: {'p_user_id': userId, 'p_order_id': orderId},
    );
  }

  /// 特定ユーザーのスター獲得履歴を取得する
  Future<List<Map<String, dynamic>>> getByUserId(String userId) async {
    final response = await _supabase
        .from(Tables.starAcquisitions)
        .select()
        .eq('user_id', userId)
        .order('created_at', ascending: false);
    return response;
  }
}
