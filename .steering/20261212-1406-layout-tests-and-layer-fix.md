# #1406 商品一覧・店舗選択のはみ出しテストと、層の違反 2 件の解消

## 目的

- 商品一覧・店舗選択に、はみ出しの総当たりテスト（`testLayoutMatrix`）を足す
- #1326 で残した層の違反 2 件（`screens → data`）を直し、`_knownViolations` を空にする
- 1.3 倍・幅 360px で失敗する既存テスト 3 件の原因を調べる

## 原因

- 商品一覧: 画面が `DataLoadingPerformanceHelper`（Firebase Performance を直接呼ぶ）と `ProductRepository` を直接使うので、Widget テストで描画できない
- 店舗選択: `store_selection.dart` は GoogleMap のタブを含み、Widget テストで描画できない。地図タブはコンストラクタで差し替えられない

## 案

| | A: Service を足し、計測も Service に移す | B: 画面の `ref.read(...)` を型注釈なしにして import だけ消す |
|---|---|---|
| 手を入れる層 | `services/` と `provider/` と画面 | 画面だけ |
| 層のルール（`.claude/rules/flutter/layer-imports.md`）との整合 | 合う（Service 経由） | 検査は通るが、画面が Repository を使う事実は変わらない |
| 既存で同じ問題を解いている箇所 | `NotificationSettingService` `CartService`（#1326） | なし |

採用は **A**。理由: 同じ問題を #1326 で同じ形で解いており、テストで Service だけ差し替えられる。

店舗選択は「地図の画面と同じ扱い」（`_cannotTest`）にする。地図以外で描画できる `近くの店舗` タブには、総当たりテストを別に足す（お気に入りタブは `FavoriteStoreService()` を直接生成しており、差し替えられないので今回は対象外）。

## 変更ファイル

- 新規 `lib/services/mobile_order_pay/tab_order/product_catalog_service.dart`: 商品の取得と、その計測（`products_data_load` のトレース名・属性は変えない）
- 新規 `lib/services/mobile_order_pay/store/store_service.dart`: 近隣店舗・お気に入りの取得と更新（`StoreRepository` の薄い包み）
- `lib/provider/service_providers.dart`: 上の 2 つの Provider
- `lib/screens/.../tab_order/products.dart`・`.../tab_close_distance_store/tab_close_distance_store.dart`: `data/` の import を消し、Service 経由にする
- `test/tool/layer_imports_test.dart`: `_knownViolations` を空にする
- `test/tool/layout_coverage_test.dart`: `products.dart` を `_notYetTested` から消し、`store_selection.dart` を `_cannotTest` へ
- 新規テスト: 商品一覧・近くの店舗タブの総当たり
- 既存 `tab_close_distance_store_test.dart`: 差し替え先を Service に変える

## 検証方法

- `flutter analyze`、`flutter test test/tool test/screens/starbucks_user_side/mobile_order_pay`
- 新しい総当たりテストが、はみ出しを起こすと落ちること（商品名を長くして確かめる）
- 実機・シミュレータでの見た目は未確認（#1400 と同じく別途）

## 完了条件

- 上のテストと analyze が通る
- `_knownViolations` が空で、`_notYetTested` から `products.dart` が消えている
- 1.3 倍・360px の既存 3 件の原因が分かる（直すかは原因次第。直せなければ報告）

## 途中で変えた判断・結果

- 商品一覧の総当たりテストは、本物のはみ出しを検出した（360px/1.0 倍で 0.556px、360px/1.3 倍で 12px、384px/1.3 倍で 8.9px）。原因は、グリッドのセルの高さを縦横比 0.75 で固定していたこと。`products.dart` の `_ProductGrid` を、画像＋商品名＋価格の行の高さ（文字サイズの設定を反映）から高さを決める形に直した（`SliverLayoutBuilder` と `mainAxisExtent`）。依頼の範囲外だが、テストを通すために必要な修正
- 商品名・価格の計測（`products_data_load`）は `ProductCatalogService` に移した。失敗時は計測に `load_error` を記録したうえで、例外を画面へ返す（画面は従来どおりエラー表示）
- 画像のデコードは実時間で進むため、テストでは `tester.runAsync` で待つ
- テストの `responsiveDimensionsProvider` は既定の幅 384 のままなので、幅 360 でも「狭い端末」側（画像 0.95 倍）の分岐は通らない。画面幅は `testLayoutMatrix` の指定どおりでも、この分岐は未確認
- 1.3 倍・360px で失敗する既存 3 件の原因調査は未実施
