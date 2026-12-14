import 'package:supabase_flutter/supabase_flutter.dart';

import '../../constants/supabase_tables.dart';
import '../../core/models/user_nickname.dart';

/// ニックネームテーブルのDB操作
class NicknameRepository {
  NicknameRepository(this._supabase);
  final SupabaseClient _supabase;

  /// ユーザーのニックネームを取得
  Future<UserNickname?> getUserNickname(String userId) async {
    final response = await _supabase
        .from(Tables.userNickname)
        .select('nick_name')
        .eq('user_id', userId)
        .maybeSingle();
    return response != null ? UserNickname.fromJson(response) : null;
  }

  /// ニックネームを登録・更新
  Future<void> upsertNickname(UserNickname userNickname) async {
    await _supabase.from(Tables.userNickname).upsert(userNickname.toJson()).select().single();
  }

  /// ニックネームを削除
  Future<void> deleteNickname(String userId) async {
    await _supabase.from(Tables.userNickname).delete().eq('user_id', userId);
  }
}
