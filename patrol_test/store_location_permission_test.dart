import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:patrol/patrol.dart';
import 'package:testingapp/config/app_initializer.dart';
import 'package:testingapp/screens/starbucks_user_side/map/main.dart';

import 'helpers/app_at_route.dart';

/// 位置情報の許可ダイアログ（OS のネイティブ UI）を patrol で操作する（Issue #1306）。
///
/// 期待する挙動（コードからの推測。設計書・画面仕様は未確認）:
/// - 初回に地図を開くと、`LocationNotifier` が `Geolocator.requestPermission()` を呼び、
///   OS の許可ダイアログが出る
/// - 「アプリの使用中のみ許可」を選ぶと、地図（GoogleMap）が表示される
///
/// 実行前に、エミュレータでこのアプリの位置情報の権限が未設定であること。
/// `clearPackageData` により、テストごとにアプリのデータと権限は消される。
void main() {
  patrolTest('店舗マップを開くと位置情報の許可ダイアログが出て、許可すると地図が表示される', ($) async {
    await AppInitializer.initializeApp();

    await $.pumpWidget(buildAppAt(Store.routeName));

    final dialogVisible = await $.platform.mobile.isPermissionDialogVisible(
      timeout: const Duration(seconds: 20),
    );
    expect(dialogVisible, isTrue, reason: '位置情報の許可ダイアログが表示されませんでした');

    await $.platform.mobile.grantPermissionWhenInUse();

    // 見つからなければ、ここで例外になる（失敗時のログに「何を待っていたか」が出る）
    await $(GoogleMap).waitUntilExists(timeout: const Duration(seconds: 30));
  });
}
