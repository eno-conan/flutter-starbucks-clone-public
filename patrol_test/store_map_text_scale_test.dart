import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:patrol/patrol.dart';
import 'package:testingapp/config/app_initializer.dart';
import 'package:testingapp/constants/text_scale.dart';
import 'package:testingapp/screens/starbucks_user_side/map/bubble.dart';
import 'package:testingapp/screens/starbucks_user_side/map/main.dart';

import 'helpers/app_at_route.dart';

/// 文字サイズが最大のとき、地図の画面と店舗の吹き出しがはみ出さないことを確かめる（Issue #1401）。
///
/// 地図は Widget テストで描画できないため、`test/` の総当たり（`testLayoutMatrix`）の対象外。
///
/// 期待する挙動（コードからの推測。画面仕様は未確認）:
/// - 文字の倍率が [maxTextScaleFactor] のとき、地図の画面（ヘッダー・下部のタブ）で
///   `RenderFlex overflowed` が出ない
/// - 地図のマーカーをタップすると、店舗名の吹き出し（`Bubble`）が出て、それも、はみ出さない
///
/// はみ出しの報告は debug ビルドでしか出ない。`patrol test` の既定（debug）で実行すること。
///
/// 実行前に:
/// - エミュレータでこのアプリの位置情報の権限が未設定であること（`clearPackageData` で毎回消える）
/// - 位置情報は拒否する。拒否すると地図の中心が東京駅丸の内店のマーカーになり、
///   その位置をタップして吹き出しを開く（現在地を許可すると中心が現在地になり、マーカーを狙えない）
void main() {
  patrolTest('文字サイズが最大でも、地図の画面と店舗の吹き出しがはみ出さない', ($) async {
    await AppInitializer.initializeApp();

    await $.pumpWidget(buildAppAt(Store.routeName, textScale: maxTextScaleFactor));

    if (await $.platform.mobile.isPermissionDialogVisible(timeout: const Duration(seconds: 20))) {
      await $.platform.mobile.denyPermission();
    }

    // 見つからなければ、ここで例外になる（失敗時のログに「何を待っていたか」が出る）
    await $(GoogleMap).waitUntilExists(timeout: const Duration(seconds: 30));

    // マーカーは 5 件ずつ 50ms 間隔で足されるので、全部が載るのを待つ
    await $.pump(const Duration(seconds: 3));

    // 地図の中心 = 東京駅丸の内店のマーカーの位置。マーカーの画像は中心の上に載るので、
    // 画像の高さの範囲で、上へずらしながらタップして、吹き出しが出る位置を探す
    final mapCenter = $.tester.getCenter(find.byType(GoogleMap));
    for (final dy in <double>[-8, -16, -24, -4, 0, -32]) {
      await $.tester.tapAt(mapCenter + Offset(0, dy));
      await $.pump(const Duration(milliseconds: 500));
      if ($(Bubble).exists) {
        break;
      }
    }

    // 見つからなければ、マーカーをタップできていない（タップ位置の探索の範囲を見直す）
    await $(Bubble).waitUntilExists(timeout: const Duration(seconds: 5));

    // はみ出しは例外として溜まる。ここまでに 1 件でもあれば失敗にする
    expect($.tester.takeException(), isNull, reason: '文字サイズ最大でレイアウトがはみ出しました');
  });
}
