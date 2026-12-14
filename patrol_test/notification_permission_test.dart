import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/config/app_initializer.dart';
import 'package:testingapp/constants/supabase_tables.dart';
import 'package:testingapp/core/services/device/device_id_service.dart';
import 'package:testingapp/data/repository/user_fcm_tokens.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_user_side/signin/login.dart';

import 'helpers/app_at_route.dart';

/// ログイン直後の通知許可ダイアログ（OS のネイティブ UI）を patrol で操作する（Issue #1306）。
///
/// 期待する挙動（コードからの推測。設計書・画面仕様は未確認）:
/// - ログインに成功すると `FcmTokenSyncService` が通知許可を求め、OS のダイアログが出る
/// - 許可すると、この端末の `user_fcm_tokens.is_notify` が true で登録される
/// - 拒否すると、この端末の `user_fcm_tokens.is_notify` が false で登録される
///
/// 実行前に:
/// - テスト用のアカウントを用意し、`patrol_test/test_user.json`（`.gitignore` 対象。
///   書き方は `test_user.json.example`）に、メールアドレスとパスワードを書く
/// - 次のように、`--dart-define-from-file` で渡す
///   `patrol test -d <デバイス ID> --dart-define-from-file=patrol_test/test_user.json --target patrol_test/notification_permission_test.dart`
///
/// 注意:
/// - 実行のたびに、そのアカウントの `user_fcm_tokens` に、この端末の行が 1 行できる
///   （`clearPackageData` で端末 ID と FCM トークンが毎回変わるため、アプリの掃除では消えない）。
///   テストは終了時に、自分の端末の行だけを消す（失敗したときも消す）。
///   本番の Supabase を指している場合は、実ユーザーのアカウントでは実行しない
/// - Android 13 以上のエミュレータが前提（通知の許可ダイアログが出る）
const _email = String.fromEnvironment('TEST_USER_EMAIL');
const _password = String.fromEnvironment('TEST_USER_PASSWORD');

void main() {
  patrolTest('ログイン直後の通知許可ダイアログで許可すると、この端末の通知設定が有効で登録される', ($) async {
    try {
      await _loginAndWaitForPermissionDialog($);

      await $.platform.mobile.grantPermissionWhenInUse();

      await _expectDeviceNotifySetting($, expected: true);
    } finally {
      await _deleteThisDeviceRow();
    }
  });

  patrolTest('ログイン直後の通知許可ダイアログで拒否すると、この端末の通知設定が無効で登録される', ($) async {
    try {
      await _loginAndWaitForPermissionDialog($);

      await $.platform.mobile.denyPermission();

      await _expectDeviceNotifySetting($, expected: false);
    } finally {
      await _deleteThisDeviceRow();
    }
  });
}

/// ログイン画面を開き、テストユーザーでログインして、通知許可ダイアログが出るまで待つ。
Future<void> _loginAndWaitForPermissionDialog(PatrolIntegrationTester $) async {
  expect(
    _email.isNotEmpty && _password.isNotEmpty,
    isTrue,
    reason: 'TEST_USER_EMAIL / TEST_USER_PASSWORD が未設定です（--dart-define-from-file で渡してください）',
  );

  await AppInitializer.initializeApp();
  await $.pumpWidget(buildAppAt(LoginPage.routeName));

  // 通知許可は `FcmTokenSyncService` がログイン（signedIn）を受けて始める。
  // 本物のアプリでは `lib/app/app.dart` が `start()` を呼ぶが、`buildAppAt` の簡易アプリには
  // その土台がないので、ここで起動する。
  final container = ProviderScope.containerOf($.tester.element(find.byType(MaterialApp)));
  container.read(fcmTokenSyncServiceProvider).start();

  await $(const Key('login_form_email')).enterText(_email);
  await $(const Key('login_form_password')).enterText(_password);

  // キーボードがログインボタンを覆うため、ヘッダー付近をタップしてフォーカスを外す
  // （`integration_test/helpers/auth_helper.dart` と同じ手順）
  await $.tester.tapAt(const Offset(200, 80));
  await $.pump(const Duration(milliseconds: 500));
  await $(FilledButton).tap();

  final dialogVisible = await $.platform.mobile.isPermissionDialogVisible(
    timeout: const Duration(seconds: 30),
  );
  expect(dialogVisible, isTrue, reason: '通知の許可ダイアログが表示されませんでした（ログインに失敗した可能性）');
}

/// この端末の行の `is_notify` が [expected] になるのを、最大 20 秒待って確かめる。
/// 通知許可の応答のあとに、アプリが非同期で書き込むため。
Future<void> _expectDeviceNotifySetting(PatrolIntegrationTester $, {required bool expected}) async {
  final client = Supabase.instance.client;
  final userId = client.auth.currentUser?.id;
  expect(userId, isNotNull, reason: 'ログインできていません');

  final deviceId = await DeviceIdService().getDeviceId();
  final repository = UserFcmTokenRepository(client);

  final deadline = DateTime.now().add(const Duration(seconds: 20));
  bool? actual;
  while (DateTime.now().isBefore(deadline)) {
    final row = await repository.getNotificationStatus(userId: userId!, deviceId: deviceId);
    actual = row?.isNotify;
    if (actual == expected) {
      return;
    }
    await $.pump(const Duration(seconds: 1));
  }
  fail('この端末の is_notify が $expected になりませんでした（最後に読めた値: $actual。null は行が無い）');
}

/// この端末の行を消す（テストの後始末）。他の端末の行は、`device_id` で絞って、消さない。
/// ログインできていない場合は、何もしない。
Future<void> _deleteThisDeviceRow() async {
  final client = Supabase.instance.client;
  final userId = client.auth.currentUser?.id;
  if (userId == null) {
    return;
  }
  final deviceId = await DeviceIdService().getDeviceId();
  await client.from(Tables.userFcmTokens).delete().eq('user_id', userId).eq('device_id', deviceId);
}
