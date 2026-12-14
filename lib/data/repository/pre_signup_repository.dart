import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../constants/supabase_rpcs.dart';
import '../../core/models/pre_signup_user.dart';
import '../../core/models/signup_member_info.dart';

/// 仮会員登録のDB操作
///
/// `pre_signup_users` テーブルは直接参照せず、RPC と Edge Function 経由でのみ操作する。
class PreSignupRepository {
  PreSignupRepository(this._supabase);
  final SupabaseClient _supabase;

  /// トークンから仮会員情報を取得
  ///
  /// RPC関数: get_pre_signup_user_by_token（有効期限内の行のみ返す）
  /// 該当なし（無効・期限切れ）の場合は null を返す。
  Future<PreSignupUser?> getByToken(String token) async {
    final response = await _supabase.rpc<List<dynamic>>(
      Rpcs.getPreSignupUserByToken,
      params: {'p_token': token},
    );
    if (response.isEmpty) {
      return null;
    }
    return PreSignupUser.fromJson(response.first as Map<String, dynamic>);
  }

  /// 仮会員を登録（Edge Function `createPreSignupUser` 経由。メール送信はサーバー側）
  ///
  /// トークンはサーバーが生成してメールにだけ載せるため、クライアントは送らない。
  /// 409（登録済み）・429（回数超過）・503（障害）などの非2xxは [FunctionException] が投げられる。
  Future<Map<String, dynamic>> insertPreSignupUser(String email) async {
    final response = await _supabase.functions.invoke(
      'createPreSignupUser',
      body: {'email': email},
    );
    final data = response.data;
    if (data is Map<String, dynamic>) {
      return data;
    }
    if (data is String) {
      final decoded = jsonDecode(data);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    }
    throw const FormatException('createPreSignupUser のレスポンス形式が不正です');
  }

  /// 本登録（Edge Function `completeSignup` 経由）
  ///
  /// サーバーが仮登録トークンを検証してアカウントを作る。メールアドレスはトークンの行から決まる。
  /// [memberInfo] を渡すと、会員情報（プロフィール・メール設定）もサーバーが保存する。
  /// 保存に失敗したときはサーバーがアカウントを取り消し、トークンを残す（同じ URL でやり直せる）。
  /// 無効・期限切れ（410）、登録済み（409）、入力の検証エラー（400）、保存の失敗（500）などの
  /// 非2xxは [FunctionException] が投げられる。ログインは呼び出し側が行う。
  ///
  /// 戻り値は、会員情報をサーバーが保存したか。[memberInfo] を渡したのに false なら、
  /// サーバー（`completeSignup`）が会員情報に未対応の古い版のまま。
  Future<bool> completeSignup(String token, String password, {SignupMemberInfo? memberInfo}) async {
    final response = await _supabase.functions.invoke(
      'completeSignup',
      body: {'token': token, 'password': password, ...?memberInfo?.toJson()},
    );
    final data = response.data;
    return data is Map<String, dynamic> && data['memberSaved'] == true;
  }

  /// メールアドレスの重複チェック（Edge Function経由）
  Future<FunctionResponse> checkEmailExists(String email) async {
    return _supabase.functions.invoke('checkEmailExists', body: {'email': email});
  }
}
