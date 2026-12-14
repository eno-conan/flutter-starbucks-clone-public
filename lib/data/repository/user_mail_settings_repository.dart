import 'package:supabase_flutter/supabase_flutter.dart';

import '../../constants/supabase_tables.dart';
import '../../core/models/user_mail_settings.dart';

/// user_mail_settingsテーブルのDB操作
class UserMailSettingsRepository {
  UserMailSettingsRepository(this._supabase);
  final SupabaseClient _supabase;

  /// ユーザーメール設定を挿入する
  Future<void> insert(UserMailSettings userMailSettings) async {
    await _supabase.from(Tables.userMailSettings).insert(userMailSettings.toJson());
  }
}
