import 'package:supabase_flutter/supabase_flutter.dart';

import '../../constants/supabase_tables.dart';
import '../../core/models/user_profile_details.dart';

/// user_profile_detailsテーブルのDB操作
class UserProfileDetailsRepository {
  UserProfileDetailsRepository(this._supabase);
  final SupabaseClient _supabase;

  /// ユーザープロファイル詳細を挿入する
  Future<void> insert(UserProfileDetails userProfileDetails) async {
    await _supabase.from(Tables.userProfileDetails).insert(userProfileDetails.toJson());
  }
}
