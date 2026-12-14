import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:testingapp/config/app_initializer.dart';
import 'package:testingapp/constants/text_scale.dart';
import 'package:testingapp/screens/starbucks_user_side/signin/login.dart';

import 'helpers/app_at_route.dart';

/// 文字サイズが最大で、キーボードを開いたとき、ログイン画面がはみ出さないことを確かめる（Issue #1401）。
///
/// キーボードで画面の高さが縮む状態は、Widget テストの総当たり（`testLayoutMatrix`）では開けない。
///
/// 期待する挙動（コードからの推測。画面仕様は未確認）:
/// - 文字の倍率が [maxTextScaleFactor] のとき、ログイン画面（ログイン不要）で
///   `RenderFlex overflowed` が出ない
/// - メールアドレスの入力欄をタップしてキーボードを開いても、パスワード欄に移っても、はみ出さない
///
/// はみ出しの報告は debug ビルドでしか出ない。`patrol test` の既定（debug）で実行すること。
///
/// 実行前に: エミュレータで画面上のキーボードが出る設定であること
/// （物理キーボードの接続を前提にした設定だと、キーボードが出ず、確認にならない）。
void main() {
  patrolTest('文字サイズが最大でキーボードを開いても、ログイン画面がはみ出さない', ($) async {
    await AppInitializer.initializeApp();

    await $.pumpWidget(buildAppAt(LoginPage.routeName, textScale: maxTextScaleFactor));

    // 見つからなければ、ここで例外になる（失敗時のログに「何を待っていたか」が出る）
    await $('メールアドレス').waitUntilVisible();
    expect($.tester.takeException(), isNull, reason: 'キーボードを開く前にはみ出しました');

    // キーボードの開閉でレイアウトが変わるまで待つ（待たないと、縮んだ後の描画を見逃す）
    await $('メールアドレス').tap();
    await $.pump(const Duration(seconds: 1));
    expect($.tester.takeException(), isNull, reason: 'メールアドレス欄でキーボードを開いたときにはみ出しました');

    await $('パスワード').tap();
    await $.pump(const Duration(seconds: 1));
    expect($.tester.takeException(), isNull, reason: 'パスワード欄でキーボードを開いたときにはみ出しました');
  });
}
