import 'package:supabase_flutter/supabase_flutter.dart';

import '../../constants/supabase_rpcs.dart';
import '../../constants/supabase_tables.dart';

/// star_aggregationsテーブルのDB操作
class StarAggregationsRepository {
  StarAggregationsRepository(this._supabase);
  final SupabaseClient _supabase;

  /// 特定ユーザーのスター集計データを取得する
  Future<List<Map<String, dynamic>>> getByUserId(String userId) async {
    final response = await _supabase
        .from(Tables.starAggregations)
        .select('target_year_month, total_points, expiration_datetime')
        .eq('user_id', userId)
        .order('target_year_month', ascending: true);
    return response;
  }

  /// スターを交換商品の e チケットに交換する（RPC経由）
  ///
  /// 交換は注文に紐づかないため、`p_order_id` は null。
  Future<void> useStarPoints({
    required String userId,
    required int exchangeItemId,
    required double pointUsed,
  }) async {
    await _supabase.rpc<void>(
      Rpcs.useStarPoints,
      params: {
        'p_user_id': userId,
        'p_order_id': null,
        'p_exchange_item_id': exchangeItemId,
        'p_point_used': pointUsed,
      },
    );
  }
}
