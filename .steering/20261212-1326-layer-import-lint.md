# #1326 層をまたぐ import を機械で止める

## 目的

守りたい層の向きを、CI で違反が失敗する形にする。現状は文書が無く、不文のまま 12 件の逆流がある。

## 現状（`lib/` の import を集計。2026-12-12）

| 種類 | 件数 | 例 |
|---|---|---|
| 下位層 → `screens`（`constants` `core` `data` `services`） | 4 | `constants/launcher_items.dart`、`data/repository/store_order_repository.dart` |
| `shared` → `screens` | 4 ファイル | `shared/widgets/auth_state_fab.dart` ほか |
| `screens` → `data`（Repository を直接参照） | 8 | `products.dart`、`histories.dart` ほか |
| `screens` → `services` | 20 ファイル | 画面が Service を直接使う（`provider` 経由が無いもの） |

`provider → screens` と `provider → app` は 1 件ずつ（`app` は別途確認）。

## 守りたいルール（案）

1. `constants` `core` `data` `services` `provider` `utils` は `screens` を import しない
2. `shared` は `screens` を import しない
3. `screens` は `data`（Repository）を直接 import しない（`provider` 経由）

`screens → services` は 20 ファイルあり、一括では直せないため、今回のルールには入れない。

## 案

| | A: `test/tool/` のテストで import を検査 | B: `custom_lint` で lint ルールを書く |
|---|---|---|
| 手を入れる層 | テスト（CI の `flutter test` が既に実行） | `pubspec.yaml` `analysis_options.yaml` と CI |
| 依存の追加 | なし | `custom_lint` とルール用パッケージ |
| 既存の同種 | `test/tool/layout_coverage_test.dart` が同じ方式 | なし |
| 失敗の見え方 | テスト失敗（違反ファイルと行を表示） | 解析エラー（エディタにも出る） |
| リスク | エディタには出ない | analyzer のバージョン競合、`.claude/settings.json` 系の hook 対象 |

推奨は **A**。理由: 依存を足さず、同じ作りの既存テストがあり、critical ティア（pubspec・CI）に触れずに済む。エディタに出ない点は、必要になったら B へ移せる（ルールの表は共有できる）。

## 決定（ユーザー）

- 方式は **A**（`test/tool/` のテスト）
- 既存の違反は許可リストに入れず、**この作業で全部直す**（途中で変えた判断。当初案は許可リスト）
- **再変更**: `products.dart` と `tab_close_distance_store.dart` は、直すと CI の `layout_coverage_test`（`_notYetTested` の画面を直す PR にはテストが要る）で失敗する。テストを足すのは #1406 の作業のため、この 2 件だけ `_knownViolations` に残し、変更は取り消した。使い道の無くなった `StoreService` `ProductCatalogService` も削除した

## 実際の変更

違反は 17 件（調査時の集計は 16 件。`shared` の 1 件が数え漏れ）のうち 15 件を直し、2 件は #1406 に回した。直し方:

| 違反 | 直し方 |
|---|---|
| `screens → data`: AdminMfa の型 3 件（admin_mfa / create_store_account） | 型を `core/models/admin_mfa.dart` へ移す |
| `screens → data`: Cart / FcmToken の Repository を画面が直接使う | 薄い Service を追加。`CartService` を拡張、`NotificationSettingService` を新規。Provider は `service_providers.dart`（Store / Product は #1406） |
| `data → screens`: `StoreOrder` | `core/models/store_order.dart` へ移す |
| `services → screens`: `countries` `numbers` | `constants/order_name_words.dart` へ移す |
| `core → screens`: `showCurrentlyClosedDialog` | `shared/widgets/dialogs/service_status_dialogs.dart` へ移す |
| `constants → screens`: `launcher_items` | `app/launcher_items.dart` へ移す（使うのは `app` だけ） |
| `shared → screens`: ルートのパス 4 つ | `constants/route_paths.dart` に集約し、画面の `routeName` も参照 |

- ルールの文書: `.claude/rules/flutter/layer-imports.md`（`paths: lib/**/*.dart`）
- 検査: `test/tool/layer_imports_test.dart`。既知の違反 2 件（#1406 で直す）以外が増えると失敗する
- CI の `flutter test` に含まれるので、ワークフローは変えていない

## 検証

- 違反の import を 2 つ足すと、テストが失敗し、該当ファイルが出る（確認済み。元に戻した）
- `flutter test` 全件成功（1233 件）、`dart analyze` で新しい指摘なし
- 独立レビュー（`/dev-loop` の code-reviewer / qa-agent / security-agent）は未実施。`lib/services/**` を触るため critical ティア
- 実機確認は未実施（Repository 呼び出しの包み替えと import の移動のみで、画面の見た目は変えていない）
