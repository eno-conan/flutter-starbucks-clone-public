import 'package:supabase_flutter/supabase_flutter.dart';

/// 本登録（`completeSignup`）の失敗の種類。画面の案内を決める
enum SignupFailure {
  /// 410: 登録用 URL が無効・期限切れ・使用済み（サーバーは区別しない）
  invalidToken,

  /// 409: すでに会員登録済み
  alreadyRegistered,

  /// 400: 入力内容がサーバーの検証を通らない
  invalidInput,

  /// 上記以外（500・通信エラーなど）。サーバーはアカウントを取り消すので、同じ URL でやり直せる
  server;

  static SignupFailure fromError(Object error) {
    if (error is FunctionException) {
      return switch (error.status) {
        410 => invalidToken,
        409 => alreadyRegistered,
        400 => invalidInput,
        _ => server,
      };
    }
    return server;
  }

  /// ダイアログに出す文言。`invalidToken` は専用の画面へ遷移するので、文言を持たない
  String? get message => switch (this) {
    invalidToken => null,
    alreadyRegistered => 'このメールアドレスは、すでに会員登録されています。ログインしてください。',
    invalidInput => '入力内容に誤りがあります。内容を確認して、もう一度お試しください。',
    server => 'エラーが発生しました。会員登録は完了していません。しばらく時間をおいてから、もう一度お試しください。',
  };
}
