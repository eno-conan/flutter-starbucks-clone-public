import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/screens/starbucks_user_side/signin/auth_error_message.dart';

void main() {
  test('認証情報の誤りは日本語で案内し、例外の内容を含めない', () {
    final message = authFailureMessage(
      const AuthApiException(
        'Invalid login credentials',
        statusCode: '400',
        code: 'invalid_credentials',
      ),
      method: 'メールアドレス',
    );
    expect(message, 'メールアドレスまたはパスワードが正しくありません');
    expect(message, isNot(contains('Invalid')));
  });

  test('通信エラーは通信失敗の案内にする', () {
    expect(authFailureMessage(TimeoutException('x'), method: 'Google'), contains('通信に失敗'));
    expect(
      authFailureMessage(AuthRetryableFetchException(message: 'x'), method: 'Google'),
      contains('通信に失敗'),
    );
  });

  test('その他の例外は内容を出さず、方法だけ添える', () {
    final message = authFailureMessage(StateError('secret detail'), method: 'メールアドレス');
    expect(message, '認証処理に失敗しました(メールアドレス)');
    expect(message, isNot(contains('secret')));
  });
}
