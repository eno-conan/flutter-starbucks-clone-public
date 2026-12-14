import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:testingapp/config/app_initializer.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/mobileorder_tab_container.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/conversational_order.dart';

import 'helpers/app_at_route.dart';

/// 会話注文（チャット）でマイクの許可を拒否したときの案内を、patrol で確かめる（Issue #1306 段階 1）。
///
/// 期待する挙動（出どころ: docs/content/design/0008-conversational-order.md の「権限なし」の行）:
/// - マイクボタンを押すと、OS のマイク（`RECORD_AUDIO`）の許可ダイアログが出る
/// - 拒否すると、「マイクの使用が許可されていません」の確認ダイアログが出る
///   （文字での入力は、そのまま使える）
///
/// ログイン不要・書き込みなし（発話は送信しない）。
/// `clearPackageData` により、テストごとにアプリのデータと権限は消される。
void main() {
  patrolTest('チャット注文でマイクを拒否すると、設定を開く確認ダイアログが出る', ($) async {
    await AppInitializer.initializeApp();

    await $.pumpWidget(
      buildAppAt('${MobileOrderTabContainer.routeName}${MobileOrderConversationalOrder.routeName}'),
    );

    // OS のダイアログが開くので、タップ後の「画面が落ち着くまで待つ」は行わない
    await $(
      Icons.mic,
    ).tap(settlePolicy: SettlePolicy.noSettle, visibleTimeout: const Duration(seconds: 30));

    final dialogVisible = await $.platform.mobile.isPermissionDialogVisible(
      timeout: const Duration(seconds: 20),
    );
    expect(dialogVisible, isTrue, reason: 'マイクの許可ダイアログが表示されませんでした');

    await $.platform.mobile.denyPermission();

    await $('マイクの使用が許可されていません').waitUntilVisible(timeout: const Duration(seconds: 15));
  });
}
