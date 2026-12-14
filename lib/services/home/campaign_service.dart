import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/services/logger_service.dart';
import '../../data/repository/campaign_repository.dart';

/// キャンペーン管理サービス
class CampaignService {
  CampaignService(this._supabase, this._campaignRepository);

  final SupabaseClient _supabase;
  final CampaignRepository _campaignRepository;

  /// 指定したキャンペーンがアクティブかどうかを確認
  ///
  /// 未ログインでは問い合わせない（#1293）。ポリシーが TO authenticated で anon は 0 行になり、
  /// 表示は変わらない。ここで warn を出すと Crashlytics に送られるため、ログも出さない。
  Future<bool> isCampaignActive(String campaignName) async {
    if (_supabase.auth.currentUser == null) {
      return false;
    }

    try {
      final response = await _campaignRepository.getActiveCampaign(campaignName);

      if (response == null) {
        return false;
      }

      final now = DateTime.now();
      final startDate = DateTime.parse(response['start_date'] as String);
      final endDate = DateTime.parse(response['end_date'] as String);

      return now.isAfter(startDate) && now.isBefore(endDate);
    } catch (e, stackTrace) {
      LoggerService.warn('キャンペーン状態の確認に失敗しました: campaignName=$campaignName', e, stackTrace);
      return false; // エラー時は非表示
    }
  }
}
