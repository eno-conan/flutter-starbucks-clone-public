import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:testingapp/config/app_initializer.dart';
import 'package:testingapp/provider/location_state_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/mobileorder_tab_container.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/store/store_selection.dart';
import 'package:testingapp/shared/widgets/buttons/store_select_button.dart';

import 'helpers/app_at_route.dart';

/// 位置情報を許可すると、「近くの店舗」タブに店舗が出ることを確かめる（Issue #1306 段階 1）。
///
/// 期待する挙動（コードからの推測。設計書・画面仕様は未確認）:
/// - 店舗選択画面（ログイン不要）を開くと、`LocationNotifier` が位置情報の許可を求める
/// - 許可して現在地が取れたあとに「近くの店舗」タブを開くと、RPC `get_nearby_stores`（読み取りのみ）の
///   結果が店舗ごとの選択ボタン（`StoreSelectButton`）で並ぶ
///
/// 実行前に:
/// - エミュレータに現在地を設定しておく（`docs/content/development/debug.md` の `adb emu geo fix`）。
///   未設定だと現在地が取れず、下の「現在地が取れるまで待つ」で失敗する
/// - 接続先（`.env`）の `get_nearby_stores` が、設定した現在地の近くの店舗を返すこと
void main() {
  patrolTest('位置情報を許可して現在地が取れると、近くの店舗タブに店舗が表示される', ($) async {
    await AppInitializer.initializeApp();

    await $.pumpWidget(buildAppAt('${MobileOrderTabContainer.routeName}${StoreSelect.routeName}'));

    final dialogVisible = await $.platform.mobile.isPermissionDialogVisible(
      timeout: const Duration(seconds: 20),
    );
    expect(dialogVisible, isTrue, reason: '位置情報の許可ダイアログが表示されませんでした');
    await $.platform.mobile.grantPermissionWhenInUse();

    // 「近くの店舗」タブは、開いた時点の現在地で一度だけ店舗を取得する。
    // 現在地が取れる前に開くと、読み込み中のまま止まるので、先に現在地を待つ。
    final container = ProviderScope.containerOf($.tester.element(find.byType(StoreSelect)));
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (container.read(locationProvider).position == null) {
      if (DateTime.now().isAfter(deadline)) {
        fail('現在地が取れませんでした（エミュレータに現在地を設定したか確認: ${container.read(locationProvider).error}）');
      }
      await $.pump(const Duration(milliseconds: 500));
    }

    await $('近くの店舗').tap();

    // 見つからなければ、ここで例外になる（店舗の取得に失敗、または近くに店舗が無い）
    await $(StoreSelectButton).waitUntilExists(timeout: const Duration(seconds: 30));
  });
}
