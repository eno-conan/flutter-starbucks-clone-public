# ミューテーションテストの記録

回し方と読み方は、スキル `mutation-testing`（`.claude/skills/mutation-testing/`）にあります。ここには、このリポジトリで取った結果を残します（[Issue #1411](https://github.com/eno-conan/flutter-starbucks-clone/issues/1411)）。

## 2026-12-13（最初の基準）

`dart_mutant` 0.2.2、Windows、Flutter 3.50.1 で実行しました。

全対象の結果は、2,060 件中、検出 1,516・生き残り 404・コンパイル不可 140 です。対応するテストが無く、実行できなかったファイルが 11 件あります。この時点で、`sanitization_utils` と `passkey_prompt_policy` はテスト追加後です。

| 対象 | 件数 | 検出 | 生き残り | 備考 |
|---|---|---|---|---|
| `utils/sanitization_utils` | 27 | 18 | 9 | テスト追加前は 15 |
| `services/passkey_prompt_policy` | 85 | 72 | 9 | テスト追加前は 21。レビュー対応後に再実行 |
| `order_validation_service` | 36 | 6 → 14 | 21 → 13 | テスト追加後に再実行 |
| `order_creation_service` | 11 | 2 → 7 | 9 → 4 | テスト追加後に再実行 |
| `star_acquisition_service` | 16 | 5 | 7 | 生き残りはログのみ |
| `order_rejection` | 10 | 7 | 0 | |
| `order_draft_resolver` | 451 | 348 | 86 | 未仕分け |
| `stub_order_assistant_gateway` | 501 | 428 | 53 | 未仕分け |
| `ordinal_choice_resolver` | 146 | 91 | 50 | 未仕分け |
| `remote_order_assistant_gateway` | 294 | 225 | 49 | 未仕分け |
| `conversational_order_service` | 60 | 10 | 45 | 未仕分け |
| `order_entry_planner` | 206 | 149 | 32 | 未仕分け |
| `order_turn_responder` | 147 | 111 | 17 | 未仕分け |
| `speech_to_text_input` | 70 | 46 | 15 | 未仕分け |

未仕分けの対象は、[Issue #1411](https://github.com/eno-conan/flutter-starbucks-clone/issues/1411) の後続で扱います。

??? info "対応するテストが無く、実行できなかった 11 ファイル（`lib/services/` 配下）"
    - `mobile_order_pay/conversational_order/order_assistant_gateway.dart`
    - `mobile_order_pay/conversational_order/speech_input.dart`
    - `mobile_order_pay/order_settlement_service.dart`
    - `mobile_order_pay/store/store_availability_service.dart`
    - `mobile_order_pay/store/store_cache_service.dart`
    - `mobile_order_pay/store/store_service.dart`
    - `mobile_order_pay/store/tab_close_distance_store_service.dart`
    - `mobile_order_pay/store/tab_favorite_stores_service.dart`
    - `mobile_order_pay/store/update_cart_service.dart`
    - `mobile_order_pay/tab_order/product_catalog_service.dart`
    - `rewards/star_history_service.dart`

## 見つけて塞いだ穴

- サニタイズ: 大文字の `JAVASCRIPT:` などの除去と、除去後の中身が未確認だった。
- パスキー提案: 「3 回断られたら提案しない」の判定を消しても、範囲外の添字の例外で同じ結果になり、気づけなかった。間隔の 7 日・30 日の境界と、履歴を読めないときの扱いも未確認だった。
- 注文の事前検証: 閉店までの残り分数と、結果に持たせる例外が未確認だった。
- 注文作成: 注文 ID が注文ごとに変わること、`getOrderById` が未確認だった。

## 残した生き残り

- ログと、画面向けの文言。
- 同じ動きになる変更（空文字の早期 return など）。
- サニタイズの `<script>` 除去: 先に HTML エスケープするため、このパターンは一致しない（到達しないコード）。
- 注文 ID の桁数（16）: 仕様の記載が見つからないため、テストで固定していない。
- 残り分数の計算の一部: 現在時刻を差し替えられないため、実行する時刻が毎時 0 分のときは検出できない（推定）。
