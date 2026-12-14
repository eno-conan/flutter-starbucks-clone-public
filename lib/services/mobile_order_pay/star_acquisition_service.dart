import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/services/logger_service.dart';
import '../../data/repository/star_acquisition_repository.dart';

///スター獲得時のデータを扱うサービス
class StarAcquisitionService {
  StarAcquisitionService(this._supabase, this._starAcquisitionRepository);
  final SupabaseClient _supabase;
  final StarAcquisitionRepository _starAcquisitionRepository;

  /// 星獲得データをテーブルに挿入する
  ///
  /// 付与するスター数はサーバー側（RPC）が注文の税込金額から計算するため、クライアントは送らない。
  Future<void> insertStarAcquisition({required String orderId}) async {
    // ログインユーザーのIDを取得
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      throw Exception('ユーザーがログインしていません');
    }

    try {
      await _starAcquisitionRepository.insertStarAcquisition(userId: userId, orderId: orderId);
    } catch (e, stackTrace) {
      LoggerService.warn('星獲得データの登録に失敗しました: orderId=$orderId', e, stackTrace);
      throw Exception('Failed to insert star acquisition data: $e');
    }
  }

  /// 特定ユーザーの星獲得履歴を取得する（オプション機能）
  Future<List<Map<String, dynamic>>> getStarAcquisitionsByUserId(String userId) async {
    try {
      return await _starAcquisitionRepository.getByUserId(userId);
    } catch (e, stackTrace) {
      LoggerService.warn('星獲得履歴の取得に失敗しました', e, stackTrace);
      throw Exception('Failed to get star acquisitions: $e');
    }
  }
}
