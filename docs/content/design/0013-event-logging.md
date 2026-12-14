# 0013: 操作イベントログ（命名規則・パラメータ定義・主要操作の一覧）

| 項目 | 内容 |
|---|---|
| ステータス | **Draft** |
| 影響度ティア | **trivial**（`docs/**` のみ。実装は #1310 以降） |
| 関連 Issue | [#1309](https://github.com/eno-conan/flutter-starbucks-clone/issues/1309)（本設計書）/ #1310（送信基盤）/ #1311（導線への組み込み）/ #1312（設計スキル）/ #1313（ID の統一） |
| 親 Issue | [flutterkaigi-2026-summary#3](https://github.com/eno-conan/flutterkaigi-2026-summary/issues/3) の A1 |
| 対象 | ホーム・モバイルオーダー・Pay・e チケットの**主要な操作**（収益・離脱に関わるもの） |
| 対象外 | 画面内の全ボタン、ログイン・会員登録、店舗側画面、イベント送信の実装 |

## 要約（TL;DR）

- 何を決めるか: アプリの操作を計測するときの「イベントの名前の付け方」「可変の値の持たせ方」「何を計測するか」。
- なぜ決めるか: 計測が無く、後から付けると名前や値がばらばらになり、集計できなくなるため。
- 方式: イベントコードは `<操作種別>_<操作対象>`（snake_case）に固定し、可変の値はパラメータに分ける。一覧は表（1 行 1 イベント）で持つ。

## 1. 背景

- 現状: `pubspec.yaml` に `firebase_analytics` は無く、操作の計測は無い。障害は Crashlytics、ログは `LoggerService` で追っている。
- 問題:

| # | 問題 | 詳細 |
|---|---|---|
| 1 | 計測が無い | 「ホーム → オーダー → 決済」のどこで離脱しているかが分からない |
| 2 | 名前の規則が無い | 付ける人ごとに `tap_order` / `orderTap` / `order_button_click` のようにばらつく |
| 3 | 可変の値の持たせ方が無い | 店舗や商品をイベント名に混ぜると、イベントの種類が際限なく増える |

## 2. ゴールと非ゴール

**ゴール:**

- 命名規則とパラメータ定義の形式が、この文書に書かれている。
- 主要操作の一覧があり、#1310 の型定義と #1311 の組み込みが、この表だけを見て作業できる。

**非ゴール:**

- 全ボタンの網羅（工数が #1309 を超える。主要操作に絞り、足りない分は #1311 の中で表に追記する）。
- 送信先（GA4・Adjust など）ごとの名前の変換（#1310 で扱う。ここでは送信先に依存しない名前にする）。
- ログイン・会員登録の計測（導線が別で、パスキー・OAuth の扱いが絡む。必要になったら別の Issue にする）。

## 3. 設計

### 3.1 命名規則

- 形式: `<操作種別>_<操作対象>`。小文字の英数字と `_` だけ。日本語・大文字・空白・`-` は使わない。
- 操作種別は次の語彙に固定する。新しい語を足すときは、この表を先に直す。

| 操作種別 | 意味 | 例 |
|---|---|---|
| `view` | 画面が表示された | `view_screen` |
| `tap` | ボタン・カードをタップした（結果はまだ分からない） | `tap_order_button` |
| `select` | 選択肢から 1 つ選んだ | `select_store` |
| `add` | 何かを追加した | `add_cart_item` |
| `toggle` | オン・オフを切り替えた | `toggle_favorite_store` |
| `submit` | 確定の操作をした（送信・決済など。結果はまだ分からない） | `submit_order` |
| `success` | `submit` が成功した | `success_order` |
| `fail` | `submit` が失敗した | `fail_order` |

- 操作の「結果」は、`submit` と別のイベント（`success_*` / `fail_*`）にする。1 つのイベントにして成否をパラメータにすると、ファネルの集計で扱いにくくなるため。
- 操作対象は、画面の文言ではなく役割の名前にする（文言が変わっても、名前を変えないため）。

### 3.2 パラメータ

- 可変の値は、イベントコードに混ぜず、パラメータで持つ。
- パラメータ名も snake_case。同じ意味の値は、イベントが違っても同じ名前にする。
- **個人情報を載せない**: メールアドレス・氏名・ニックネーム・電話番号・カード番号・位置情報は禁止。ユーザーの識別は #1313 の ID だけで行う。

| パラメータ | 型 | 意味 | 個人情報 |
|---|---|---|---|
| `screen_id` | 文字列 | 画面の識別子（3.4 の表の値） | なし |
| `source_screen_id` | 文字列 | 操作の起点になった画面 | なし |
| `store_number` | 文字列 | 店舗番号（店舗は公開情報） | なし |
| `product_id` | 文字列 | 商品 ID | なし |
| `pickup_method` | 文字列 | 受け取り方法（`OrderType` の `toGo` / `insideStore` / `driveThru`。`order_type.dart`） | なし |
| `item_count` | 整数 | カート内の点数 | なし |
| `amount_jpy` | 整数 | 金額（円）。入金額・注文の合計 | なし |
| `order_id` | 文字列 | 注文 ID（`success_order` のとき） | なし（ユーザーとは #1313 の ID で結ぶ） |
| `error_code` | 文字列 | 失敗の分類（例外のメッセージ全文は入れない） | なし |

- `error_code` には、例外の文字列をそのまま入れない。メッセージに個人情報が混ざりうるため、分類した短いコード（`store_closed`・`validation`・`network`・`unknown` など）にする。

### 3.3 イベントの一覧（主要操作）

「実装の場所」は、現時点のコードで該当する処理の位置。コードが変わったら、コードを正とする。

**ホーム**

| イベントコード | 操作 | パラメータ | 実装の場所 |
|---|---|---|---|
| `tap_order_button` | ホームの「オーダーする」を押した | `source_screen_id` | `home/widgets/mobileorder.dart` |
| `tap_star_exchange` | ホームから「スターの交換」へ進んだ | `source_screen_id` | `home/widgets/star_reward.dart` |

**モバイルオーダー**

| イベントコード | 操作 | パラメータ | 実装の場所 |
|---|---|---|---|
| `select_store` | 店舗を選んだ | `store_number` | `mobile_order_pay/store/` |
| `toggle_favorite_store` | お気に入り店舗を追加・解除した | `store_number` | `mobile_order_pay/store/` |
| `select_pickup_method` | 受け取り方法を選んだ | `pickup_method` | `tab_order/pickup_method.dart` |
| `select_product` | 商品を選んで詳細を開いた | `product_id` | `tab_order/products.dart` |
| `add_cart_item` | カートに追加した | `product_id`、`item_count` | `tab_order/product_selected/add_to_cart_button.dart` |
| `tap_conversational_order_entry` | 会話注文の入口を押した | `source_screen_id` | `tab_order/order/conversational_order_entry_section.dart` |
| `submit_order` | 決済ボタンを押し、注文を確定する処理を始めた | `store_number`、`item_count`、`amount_jpy` | `tab_order/order/total_payment_sections.dart` |
| `success_order` | 注文が成功した | `order_id`、`store_number`、`amount_jpy` | `orderSettlementProvider` の成功時 |
| `fail_order` | 注文が失敗した（営業時間外などの検証失敗を含む） | `store_number`、`error_code` | 同上 |
| `tap_reorder_button` | 履歴の詳細から再注文を押した | `store_number` | `tab_histories/histories_detail.dart` |

**Pay**

| イベントコード | 操作 | パラメータ | 実装の場所 |
|---|---|---|---|
| `tap_pay_button` | 「支払い」を押してコードを出した | `source_screen_id` | `pay/components/fab_actions_section.dart` |
| `tap_deposit_button` | 「入金」を押した | `source_screen_id` | `pay/components/fab_add_balance.dart` |
| `submit_deposit` | 入金額を確定した | `amount_jpy` | `pay/components/fab_add_balance.dart` |

**e チケット**

| イベントコード | 操作 | パラメータ | 実装の場所 |
|---|---|---|---|
| `tap_eticket_exchange` | e チケットの画面から、スター交換へ進んだ | `source_screen_id` | `e_ticket/widgets/tab_available_tickets.dart` |

!!! warning "Pay の入金は、現状は模擬の処理"
    - `_performDeposit`（`fab_add_balance.dart`）は、2 秒待って成功ダイアログを出すだけで、実際の入金は行っていない。
    - `submit_deposit` に対する `success_deposit` / `fail_deposit` は、入金が実装された時点で表に足す。**今は足さない**（成功と書くと、集計が実態と食い違うため）。

### 3.4 画面表示（`view_screen`）

- 画面表示は、操作ごとにイベントを作らず、1 つのイベント `view_screen` と `screen_id` で表す。画面の数だけイベントの種類を増やさないため。
- 送信は #1311 で、go_router の observer から一括で行う想定。画面側のコードには書かない。
- `screen_id` は、各画面クラスの `routeName` から先頭の `/` を除いた値を使う。

| `screen_id` | 画面 | 定義 |
|---|---|---|
| `starbucks_top_page` | ホーム | `Home.routeName` |
| `mobileorder_pay_top` | モバイルオーダー（タブの入口） | `MobileOrderTabContainer.routeName` |
| `store_select_top` | 店舗選択 | `StoreSelect.routeName` |
| `mobile_order_products` | 商品一覧 | `MobileOrderProducts.routeName` |
| `mobile_order_product_select` | 商品詳細 | `MobileOrderSelectedProduct.routeName` |
| `mobile_order_conversation` | 会話注文 | `MobileOrderConversationalOrder.routeName` |
| `mobile_order_pay_success` | 注文完了 | `OrderSuccessScreen.routeName` |
| `starbucks_mobileorder_history_detail` | 注文履歴の詳細 | `MobileOrderPayTabHistoriesHistoryDetail.routeName` |
| `starbucks_pay_top_page` | Pay | `Pay.routeName` |
| `pay_payment_page` | Pay の入金画面 | `PayPayment.routeName` |
| `starbucks_eticket_top` | e チケット | `ETicket.routeName` |
| `starbucks_eticket_available_use_in_store` | e チケットの店頭利用 | `ETicketUseInStore.routeName` |

- `routeName` の中には、`/` で始まらないものがある（例: `setting_page_switch_notify_setting`）。observer 側で、先頭の `/` の有無をそろえる。

### 3.5 GA4 の制限（未確認）

!!! question "GA4 の上限は、まだ確認できていない"
    - 未確認の項目: イベント名・パラメータ名・値の文字数の上限、1 イベントあたりのパラメータ数、予約された名前や接頭辞。
    - 理由: 公式文書（`support.google.com` と `firebase.google.com`）に、このセッションのネットワークから接続できなかった。
    - 対応: #1310 に着手する前に、公式文書で確認し、この節を数値で書き直す。確認前に、長さや個数を決め打ちしない。

## 4. 検討した代替案

| 案 | 長所 | 短所 | 採用しなかった理由 |
|---|---|---|---|
| 一覧を YAML / JSON にする | 型の生成や付け漏れの検出に直接つなげられる | 形式を先に決める作業が増え、#1309 が膨らむ | 本 Issue は設計の合意が目的。表の列をそろえておき、#1310 で機械化する |
| 画面ごとにイベントを作る（`view_home` など） | 名前から画面が分かる | 画面が増えるたびに種類が増える | `view_screen` + `screen_id` で足りる |
| 成否を 1 つのイベントのパラメータにする | イベント数が減る | ファネルで「確定したが失敗」を数えにくい | `submit_*` と `success_*` / `fail_*` に分ける |

## 5. 横断的関心事

| 観点 | 検討内容 |
|---|---|
| セキュリティ | パラメータに、トークン・メールアドレス・カード番号・位置情報を載せない |
| プライバシー | ユーザーの識別は #1313 の ID だけ。Analytics 追加に伴う App Privacy・データセーフティの更新は #1310 で行う |
| 互換性 | 該当なし（新規。既存の計測は無い） |
| 性能 | 該当なし（送信は非同期。#1310 で、debug ビルドはログ出力のみにする） |
| 可観測性 | `LoggerService` とは別。`error_code` は分類した短いコードにする |
| テスト | 該当なし（設計書のみ）。#1310 でイベント定義の型テストを足す |
| アクセシビリティ・多言語 | 該当なし |

## 6. 移行とロールアウト

1. この設計書の合意（本 Issue）。
2. #1310: 3.1・3.2 を型で表し、送信先を差し替えられる形にする。3.5 を数値で書き直す。
3. #1311: 3.3・3.4 の表に沿って、導線に組み込む。足りない操作はこの表に追記してから実装する。
4. 戻し方: 設計書のみのため、戻す対象は無い。

## 7. 未解決の論点

| # | 論点 | 選択肢 | 推奨 | 決める人 |
|---|---|---|---|---|
| 1 | GA4 の標準イベント（`screen_view` など）を使うか | 標準を使う / `view_screen` を自前で持つ | 公式文書を確認してから決める（3.5 が前提） | 開発者 |
| 2 | 一覧を機械可読にする時期 | #1310 で YAML 化 / #1311 の後 | #1310 | 開発者 |
| 3 | ホームの直近注文カード（`_navigateToOrderDetail`）の扱い | 一覧に足す / 足さない | コードを読んで目的を確かめてから決める（今回は未確認） | 開発者 |
| 4 | ログイン・会員登録の計測 | 別 Issue にする / この設計書に足す | 別 Issue | 開発者 |

## 8. 決定事項と実装時の差分

- 未合意（Draft）。

## 9. 参考

- Issue: #1309・#1310・#1311・#1312・#1313、親 Issue（flutterkaigi-2026-summary#3）
- 元にしたセッション要約: [全画面・全操作のイベント送信を、AIに任せられる形にする](https://github.com/eno-conan/flutterkaigi-2026-summary/blob/main/summaries/gM7EPZfisNc.md)
- 関連設計書: [0009: 画面遷移](0009-navigation.md)（ルート構成と `routeName`）
