import 'package:supabase_flutter/supabase_flutter.dart';

import '../../constants/provided_status.dart';
import '../../constants/supabase_rpcs.dart';
import '../../constants/supabase_tables.dart';
import '../../core/models/store_order.dart';

/// 店舗側の注文に関するDB操作
class StoreOrderRepository {
  StoreOrderRepository(this._supabase);
  final SupabaseClient _supabase;

  /// 店舗の注文一覧を取得する。
  ///
  /// 返るのは、当日（日本時間 0:00 以降）の未提供（`pending` / `preparing`）の注文だけ。
  /// 絞り込みは、DB 関数 `get_store_order_list` が行う（前日以前の注文は返らない）。
  Future<List<StoreOrder>> getStoreOrders(String userId) async {
    final List<dynamic> response = await _supabase.rpc(
      Rpcs.getStoreOrders,
      params: {'p_user_id': userId},
    );
    return StoreOrder.fromJsonList(response);
  }

  /// ユーザーが紐づく店舗の番号を返す。店舗アカウントでなければ null。
  ///
  /// `store_profiles` の RLS（自分の行だけ読める）に依存する。
  /// 他人の行は返らないので、[userId] はログイン中のユーザー自身を渡す。
  Future<String?> getMyStoreNumber(String userId) async {
    final Map<String, dynamic>? row = await _supabase
        .from(Tables.storeProfiles)
        .select('store_number')
        .eq('user_id', userId)
        .maybeSingle();
    return row?['store_number'] as String?;
  }

  /// 提供状態を [from] から [to] へ更新する。
  ///
  /// 許可する遷移は、未受付 → 準備完了（`preparing`。Push 通知の契機）と、
  /// 準備完了 → 受取済（`provided`）だけ。それ以外は [ArgumentError]。
  /// DB 関数 `update_store_order_status` を呼ぶ。エラーは SQLSTATE（`PostgrestException.code`）で判定する。
  ///
  /// - `P0002`（注文なし・他店の注文）、`55000`（状態が [from] でない＝競合・二度押し）: [StateError]
  /// - `42501`（未ログイン・担当者でない）、`22023`（不正な遷移）など: [PostgrestException] のまま伝える
  Future<void> updateProvidedStatus(
    String orderId, {
    required ProvidedStatus from,
    required ProvidedStatus to,
  }) async {
    final isAllowed =
        (from == ProvidedStatus.pending && to == ProvidedStatus.preparing) ||
        (from == ProvidedStatus.preparing && to == ProvidedStatus.provided);
    if (!isAllowed) {
      throw ArgumentError('許可されていない状態の遷移です: ${from.statusValue} -> ${to.statusValue}');
    }

    try {
      await _supabase.rpc<void>(
        Rpcs.updateStoreOrderStatus,
        params: {'p_order_id': orderId, 'p_from': from.statusValue, 'p_to': to.statusValue},
      );
    } on PostgrestException catch (error) {
      if (error.code == _sqlStateNoData || error.code == _sqlStateObjectNotInPrerequisiteState) {
        throw StateError('提供状態を更新できませんでした（対象が無い、または状態が変わっています）');
      }
      rethrow;
    }
  }

  // 注文なし・他店の注文
  static const String _sqlStateNoData = 'P0002';
  // 状態が from と違う（競合・二度押し）
  static const String _sqlStateObjectNotInPrerequisiteState = '55000';
}
