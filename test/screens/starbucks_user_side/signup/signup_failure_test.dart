import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/screens/starbucks_user_side/signup/signup_failure.dart';

void main() {
  group('SignupFailure.fromError', () {
    test('FunctionException の status を失敗の種類に分ける', () {
      expect(SignupFailure.fromError(FunctionException(status: 410)), SignupFailure.invalidToken);
      expect(
        SignupFailure.fromError(FunctionException(status: 409)),
        SignupFailure.alreadyRegistered,
      );
      expect(SignupFailure.fromError(FunctionException(status: 400)), SignupFailure.invalidInput);
    });

    test('500・503・その他の status は server', () {
      for (final status in [429, 500, 502, 503]) {
        expect(
          SignupFailure.fromError(FunctionException(status: status)),
          SignupFailure.server,
          reason: 'status=$status',
        );
      }
    });

    test('通信エラーなど FunctionException 以外は server', () {
      expect(SignupFailure.fromError(TimeoutException('timeout')), SignupFailure.server);
      expect(SignupFailure.fromError(Exception('network')), SignupFailure.server);
    });
  });

  group('SignupFailure.message', () {
    test('invalidToken は専用の画面へ遷移するので文言を持たない', () {
      expect(SignupFailure.invalidToken.message, isNull);
    });

    test('それ以外は利用者向けの文言を持つ', () {
      for (final failure in SignupFailure.values.where((f) => f != SignupFailure.invalidToken)) {
        expect(failure.message, isNotEmpty, reason: failure.name);
      }
    });

    test('server の文言は、登録が完了していないことを伝える', () {
      expect(SignupFailure.server.message, contains('完了していません'));
    });
  });
}
