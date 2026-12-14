import 'package:supabase_flutter/supabase_flutter.dart';

/// 店舗アカウントの作成（管理者専用）
///
/// Edge Function `createStoreAccount` 経由でのみ作る。管理者かどうかの本当の判定はサーバー側
/// （`auth.getUser` と `app_metadata.role`）で行う。ログイン中の access token は自動で付く。
class StoreAccountAdminRepository {
  StoreAccountAdminRepository(this._supabase);
  final SupabaseClient _supabase;

  /// 店舗アカウントを作る。
  ///
  /// [confirmDuplicate] が false で、その店舗番号に既存のアカウントがあるときは、
  /// 何も作らずに 409（`Store already has account`）が返る。確認のうえ true で再送する。
  /// 400・401・403・409・429・5xx などの非2xxは [FunctionException]、
  /// 通信失敗は [FunctionsFetchException]（status=0）が投げられる。
  Future<void> createStoreAccount({
    required String email,
    required String storeNumber,
    required String password,
    bool confirmDuplicate = false,
  }) async {
    await _supabase.functions.invoke(
      'createStoreAccount',
      body: {
        'email': email,
        'storeNumber': storeNumber,
        'password': password,
        'confirmDuplicate': confirmDuplicate,
      },
    );
  }
}
