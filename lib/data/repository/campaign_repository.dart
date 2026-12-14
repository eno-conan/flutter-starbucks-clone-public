import 'package:supabase_flutter/supabase_flutter.dart';

import '../../constants/supabase_tables.dart';

/// campaign_settingsテーブルのDB操作
class CampaignRepository {
  CampaignRepository(this._supabase);
  final SupabaseClient _supabase;

  /// 指定したキャンペーン名のアクティブなキャンペーン設定を取得する
  Future<Map<String, dynamic>?> getActiveCampaign(String campaignName) async {
    return _supabase
        .from(Tables.campaignSettings)
        .select('start_date, end_date, is_active')
        .eq('campaign_name', campaignName)
        .eq('is_active', true)
        .maybeSingle();
  }
}
