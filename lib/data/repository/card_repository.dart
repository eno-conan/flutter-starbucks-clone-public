import 'package:supabase_flutter/supabase_flutter.dart';

import '../../constants/supabase_tables.dart';
import '../../core/models/card_model.dart';

/// カードテーブルのDB操作
class CardRepository {
  CardRepository(this._supabase);
  final SupabaseClient _supabase;

  /// メインカード情報を取得
  Future<CardModel?> getMainCard() async {
    final response = await _supabase
        .from(Tables.cards)
        .select('card_id, card_name, image_url, balance')
        .eq('is_main', true)
        .maybeSingle();
    return CardModel.fromJsonOrNull(response);
  }
}
