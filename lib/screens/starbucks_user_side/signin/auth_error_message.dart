import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/logger_service.dart';

/// ログイン失敗時に利用者へ見せるメッセージを返す。
///
/// 例外の内容（英語のメッセージ・内部情報）は画面に出さず、ログにだけ残す。
/// メールアドレス・パスワードは例外に含まれないため、ログにも出ない。
String authFailureMessage(Object error, {required String method}) {
  LoggerService.warn('認証処理に失敗しました($method)', error);

  if (error is AuthRetryableFetchException ||
      error is SocketException ||
      error is TimeoutException) {
    return '通信に失敗しました。電波の良い場所で、もう一度お試しください';
  }
  if (error is AuthApiException &&
      (error.code == 'invalid_credentials' || error.statusCode == '400')) {
    return 'メールアドレスまたはパスワードが正しくありません';
  }
  return '認証処理に失敗しました($method)';
}
