# 0007: スター・リワード（獲得・集計・有効期限・表示・交換）

| 項目 | 内容 |
|---|---|
| ステータス | **Implemented** |
| 影響度ティア | **critical**（RPC、`supabase_schema/**`、`lib/services/**` を含む） |
| 課題・見直しの管理 | 親 Issue [#1113](https://github.com/eno-conan/flutter-starbucks-clone/issues/1113)（課題は、サブ Issue で管理する）。作成元は [#1079](https://github.com/eno-conan/flutter-starbucks-clone/issues/1079) |
| 関連設計書 | [0006: モバイルオーダー](0006-mobile-order.md)（注文の確定でスターを付与する） |
| 対象外 | e チケットの表示・利用、支払い（カード）、会員ステータスの判定 |

**実装との対応（実装後は、コードを正とする）:**

| 役割 | ファイル |
|---|---|
| リワード画面（保有スター・有効期限・交換ボタン） | `lib/screens/starbucks_user_side/rewards/rewards_screen.dart` と `sections/*.dart` |
| 獲得・交換・失効の履歴画面 | `.../rewards/history/star_history_screen.dart` / `lib/services/rewards/star_history_service.dart` |
| 交換候補の一覧と交換 | `lib/screens/starbucks_user_side/star_reward_exchange/` |
| スターの付与 | `lib/services/mobile_order_pay/star_acquisition_service.dart` → `lib/data/repository/star_acquisition_repository.dart` |
| 保有スター・集計のキャッシュ | `lib/services/home/star_points_cache_service.dart` / `star_aggregations_cache_service.dart` |
| 集計の取得 | `lib/data/repository/star_aggregations_repository.dart` |

## 要約（TL;DR）

- 何を実現するか: 注文の金額に応じてスターを貯め、貯まったスターを e チケット（交換商品）と交換できる。
- 貯める: 注文の確定のあと、獲得スターを `star_acquisitions` に記録し、年月ごとの合計（`star_aggregations`）に加算する。
- 有効期限: 対象年月の **13 か月後の 1 日**。年月ごとの合計が、期限の単位になる。
- 使う: 交換するとき、**期限の近い年月の合計から順に**差し引く。

## 1. 背景

- スターは、購入額に応じて貯まり、一定数で交換できるポイント。
- 貯めた時期によって有効期限が違うため、年月ごとに集計して持つ。
- 画面には、保有スターの合計と、年月ごとの有効期限を表示する。

## 2. ゴールと非ゴール

**ゴール:**

- 注文のたびに、獲得スターを記録し、年月ごとの合計に加算する。
- 保有スターの合計と、年月ごとの有効期限を表示する。
- スターを交換し、期限の近いものから消費する。
- 退会時は、スターの集計を削除し、獲得・利用の履歴は匿名化して残す。

**非ゴール:**

| 非ゴール | 理由 |
|---|---|
| 会員ステータス（ゴールド等）の判定 | 会員ステータス画面は、説明の表示だけ |
| 期限切れスターの自動的な失効 | 失効させる仕組みは、現状のコードに無い（3.4） |

## 3. 設計

### 3.1 スターの獲得

- 獲得のタイミングは、注文の確定のあと（[0006 の 3.6](0006-mobile-order.md)）。
- 獲得スターは、**サーバー（RPC の中）で計算する**。アプリは計算せず、値も送らない。
- 計算: `orders.price_with_tax / 60.0` を `trunc(x, 1)` で切り捨てる（税込 60 円で 1 star。列が numeric(10,1) のため、小数第 1 位まで残る）。
- 登録は、RPC `handle_star_acquisition(p_user_id, p_order_id, p_category, p_acquired_points)` が行う。
    - アプリが送るのは `p_user_id` と `p_order_id` だけ。`p_category`（既定 2）と `p_acquired_points`（既定 NULL）は、送られても無視する。
    - 検査: `auth.uid()` が NULL・`p_user_id` が `auth.uid()` と違う・本人の注文で作成から 24 時間以内のものが無い、のいずれかなら付与しない。
    - 1. `star_acquisitions` に 1 行追加する（`(order_id, category)` は一意。`ON CONFLICT DO NOTHING`）。
    - 2. 挿入できたときだけ、今月（`YYYYMM`）の `star_aggregations` に加算する。行が無ければ作る。
    - 二重の呼び出しは、何も足さずに成功を返す。
- 受け付けるのは `category = 2`（モバイルオーダー）だけ。
- 付与には、利用者ごとに、日本時間の 1 日あたり 100 star の上限がある（超える分は付与しない。3.9）。
- 関数の中で例外が起きると、例外は投げず、`{status: 'error', message}` を返す。`message` は固定の文言で、`sqlerrm` は返さない。

### 3.2 データ

| テーブル | 役割 | 主な列 |
|---|---|---|
| `star_acquisitions` | 獲得履歴 | `user_id`、`order_id`、`category`（1〜3）、`acquired_points`（0 以上）。`(order_id, category)` が一意 |
| `star_aggregations` | ユーザー・年月ごとの合計 | `(user_id, target_year_month)` が主キー、`total_points`（0 以上）、`expiration_datetime`、`expiration_flag` |
| `star_usage` | 利用履歴 | `user_id`、`order_id` または `exchange_item_id`（どちらか必須）、`point_used`（0 以上） |
| `star_rewards_exchange_items` | 交換商品のマスタ | `id`、`short_name`、`name`、`image_url`、`points` |

- `expiration_datetime` は、`star_aggregations` への INSERT / UPDATE のたびに、トリガー（`set_star_aggregation_expiration`）が `対象年月の 1 日 + 13 か月` に設定する。
- 退会時: `star_aggregations` は削除する（獲得・利用の履歴から再計算できる派生データのため）。`star_acquisitions` と `star_usage` は、行を残して `user_id` を NULL にする。
- アーカイブ: 18 か月以上前の獲得履歴・利用履歴は、ジョブがアーカイブテーブル（`star_acquisitions_archive` / `star_usage_archive`）へ退避する。

### 3.3 保有スターの表示

- 保有スターの合計は、RPC `get_total_points_with_expiration_flag_zero` で取る。`expiration_flag = false` の `total_points` の合計を返す。
- この RPC は、ユーザーを引数に取らず、RLS（`auth.uid() = user_id`）で自分の行に絞る。
- 取得の結果は、端末の SQLite のキャッシュ（有効 1 時間）に保存する。
- 画面ごとの扱い:
    - リワード画面: 毎回キャッシュを無視して取得する。
    - 交換画面: 開くたびに、キャッシュを無視して取得する（3.6）。
    - ホーム画面: 表示時に、キャッシュを更新する（完了は待たない）。
- 有効期限の一覧は、`star_aggregations` から `target_year_month`, `total_points`, `expiration_datetime` を、年月の昇順で取る。キャッシュ（有効 1 時間）を使う。画面は、既定で 3 件、「過去分を見る」で全件を表示する。

```mermaid
sequenceDiagram
    participant U as ユーザー
    participant RS as リワード画面
    participant PC as StarPointsCacheService
    participant AC as StarAggregationsCacheService
    participant DB as Supabase

    U->>RS: リワード画面を開く
    RS->>PC: getDataViaFunction（キャッシュを無視）
    PC->>DB: RPC get_total_points_with_expiration_flag_zero
    DB-->>PC: 保有スターの合計
    PC-->>RS: 合計（キャッシュにも保存）
    RS->>AC: getStarAggregations()
    alt キャッシュが有効（1 時間以内）
        AC-->>RS: キャッシュの集計
    else
        AC->>DB: SELECT star_aggregations（自分の行）
        DB-->>AC: 年月ごとの合計と有効期限
        AC-->>RS: 集計（キャッシュにも保存）
    end
    RS-->>U: 保有 Star と、年月ごとの有効期限
```

### 3.4 有効期限

- 期限は、`target_year_month` の 1 日から 13 か月後（例: 2026 年 3 月分は、2027 年 4 月 1 日）。
- 期限は、年月ごとの合計に付く。同じ月に貯めたスターは、まとめて同じ日に期限を迎える。
- **失効の処理は、現状のコードに無い。**
    - `expiration_flag` を `true` にする処理（ジョブ・関数）が、リポジトリに見当たらない。
    - 保有スターの合計（3.3）は `expiration_flag = false` の合計のため、期限を過ぎた年月の分も、フラグが立たない限り、含まれる。
    - 交換（3.6）は、`expiration_flag = false` の分だけを使う（#1257）。フラグが立たない限り、期限を過ぎた年月の分も、交換に使える（期限 `expiration_datetime` の経過は見ない）。

### 3.5 スターの利用（RPC `use_star_points`）

- `use_star_points(p_user_id, p_order_id, p_exchange_item_id, p_point_used)` は、次の順に処理する。
    1. `p_point_used` が NULL・0 以下なら、例外。
    2. 交換商品の必要スターを、マスタ（`star_rewards_exchange_items.points`）から引く。商品が無ければ例外。`p_point_used` がマスタの値と違えば、例外（端数・マスタより少ない値もここで弾く）。以降で消費するのは、マスタの値（#1257）。
    3. 保有スターの合計（`star_aggregations` の `total_points` の合計。**`expiration_flag = false` の分だけ**）が、不足していれば、例外。合計を確認する前に、集計の行を `FOR UPDATE` でロックする。
    4. `star_usage` に 1 行追加する（`point_used` はマスタの値）。
    5. `expiration_datetime` が近い年月から順に、`total_points` を減らす（`expiration_flag = false` の行だけ）。
    6. すべて消費できなければ、例外。
- 例外が起きると、全体がロールバックされる。戻り値は、`star_usage` の ID。
- 関数は `SECURITY DEFINER` で動く（変更前は `SECURITY INVOKER`。#1249）。
    - `p_user_id` を `auth.uid()` と照合し、食い違うと `42501` で失敗する。
    - `p_order_id` は無視し、`NULL` で `star_usage` に保存する。

### 3.6 スターの交換

- 「スターリワードに交換」から、交換候補の一覧を開く。画面には、保有スターと、「利用可能な eTicket」への導線が出る。
- 保有スターは、遷移元から受け取らず、交換画面が開いたときに自分で取得する（キャッシュは使わず、`get_total_points_with_expiration_flag_zero` を呼ぶ）。ホーム・リワード画面・e チケット画面のどこから開いても、同じ値が出る。取得中はローディングを出し、失敗したときは 0 を出さず、エラーと「再読み込み」を出す。
- 交換候補は、**アプリ内に固定で持つ**（6 件。表示用）。`star_rewards_exchange_items` のマスタは、アプリから参照していない。実際に引かれるスターは、サーバーがマスタの値で決める（3.5）。アプリの値とマスタは一致させる（ID 1 は、#1257 で、マスタを 25 から 30 に揃えた）。

| ID | 候補 | 必要スター |
|---|---|---|
| 1 | カスタマイズ | 30 |
| 2 | フード 300 | 90 |
| 3 | フード 500 | 130 |
| 4 | ドリンク 800 | 190 |
| 5 | コーヒー豆 1900 | 400 |
| 6 | オリジナルグッズ | 400 |

- 交換ボタンを押すと、確認ダイアログ（交換前後のスター数、「交換した場合、戻すことはできません」「有効期限から近いものから交換されます」）が出る。
- 「交換する」で、`use_star_points` を呼ぶ。`p_order_id` には `null` を渡す。
    - 以前は固定の文字列 `order_id` を渡していたが、`star_usage.order_id` は `orders(order_id)` への外部キー（`20260820020409`）のため、`23503` で失敗していた。

```mermaid
sequenceDiagram
    participant U as ユーザー
    participant UI as 交換候補の一覧
    participant SB as Supabase
    participant DB as use_star_points

    U->>UI: 交換候補を選ぶ
    UI-->>U: 確認ダイアログ（交換前後のスター数）
    U->>UI: 「交換する」
    UI->>SB: rpc use_star_points（p_user_id, p_order_id=null, 交換商品 ID, 必要スター）
    SB->>DB: 実行
    alt 成功
        DB-->>UI: star_usage の ID
        UI-->>U: ダイアログを閉じ、「eTicketに交換しました」
        UI->>SB: 保有スターを取り直す（端末のキャッシュも更新）
    else 失敗（スター不足など）
        DB-->>UI: 例外
        UI-->>U: ダイアログ内にエラーを表示（閉じない・再試行できる）
    end
```

- 処理中は「キャンセル」「交換する」を無効にし、ダイアログも閉じない（#1115）。
- 失敗の文言は 1 種類。通信が切れた場合は交換が済んでいる可能性があるので、保有 Star と eTicket の確認を促す。
- 交換後に更新するのは、交換画面と端末のキャッシュ。開いたままの前の画面の表示は、その画面が取り直すまで変わらない。

- 交換では、スターの消費の記録（`star_usage`）と同じトランザクションで、`user_tickets`（e チケット）を 1 枚発行する（#1116。マイグレーション `20261120100000_use_star_points_issue_eticket.sql`。本番へは未適用）。
    - `ticket_type = 'STAR_REWARD'`、`definition_id` = 交換商品の ID（`star_rewards_exchange_items.id`）、未使用、有効期限は交換から 90 日後（関数の `v_ticket_valid_days`）。
    - 全ての交換商品で発行する（オリジナルグッズ（ID 6）も。割引の対象は、[0014](0014-eticket-mobile-order-discount.md) のとおり、グッズ以外の 5 種）。
    - 交換が失敗（スター不足・拒否）すれば、チケットも発行されない（全体がロールバックされる）。
    - 発行されたチケットは、一覧の RPC（`get_user_available_tickets`）が、マスタの名前・画像つきで返す。
    - `user_tickets` は、利用者が直接書けない（#1282）。発行は、この RPC（`SECURITY DEFINER`）だけが行う。
    - この変更の適用前の交換（チケットが無い）は、そのまま。必要なら、手で補う。

### 3.7 履歴の画面

- 「Star獲得・交換・失効履歴」の画面は、購入履歴を月ごとにまとめて表示する。
- 現状、取得元は**固定のダミーデータ**（5 件）で、`purchase_history` を参照していない。

### 3.8 エラーの表示

| 場面 | 表示 |
|---|---|
| 保有スターの取得失敗（ホーム） | 画面には出さず、ログに記録する（合計は 0 のまま） |
| 保有スターの取得失敗（交換画面） | 「保有Starを取得できませんでした」と「再読み込み」を出す（0 は出さない） |
| 有効期限の取得失敗 | 画面には出さない（一覧は空の表示 `星集計データがありません`） |
| 交換の失敗 | 確認ダイアログ内に「交換できませんでした。保有StarとeTicketを確認してから、もう一度お試しください。」を出す |

## 4. 検討した代替案

- 有効期限の管理を、年月ごとの集計（`star_aggregations`）に持たせ、獲得の 1 件ごとには持たせない形にしている。
- ほかの代替案の記録は、見つからなかった。

## 5. 横断的関心事

| 観点 | 検討内容 |
|---|---|
| セキュリティ | `star_aggregations` は RLS で本人の行だけ（SELECT のみ）。`star_usage` の INSERT のポリシーは、20261105120000 で削除した（20261011 のマイグレーションで作ったもの）。スター 3 表の書き込み権限は anon・authenticated から外し、スターを増やせるのは RPC `handle_star_acquisition` と `use_star_points` だけ。獲得のスター数はサーバーが計算する。2 つの RPC は `SECURITY DEFINER` で、`p_user_id` を `auth.uid()` と照合する（#1249） |
| プライバシー | 退会時、履歴は匿名化し、集計は削除する |
| 互換性 | `expiration_flag` は、元は数値で、boolean に変更された（列名・RPC 名は据え置き） |
| 性能 | 保有スターと集計は、端末のキャッシュ（1 時間）を使う。リワード画面と交換画面の保有スターは、毎回取り直す |
| 可観測性 | 取得の失敗は `LoggerService` に記録する。交換の成功 / 失敗もデバッグ時のみ記録する |
| テスト | スターの付与（`StarAcquisitionService`）の単体テストと、リワード画面の Widget テスト、交換画面の保有スター取得（表示・失敗・再読み込み）の Widget テストがある。DB は、`star_points_rpc.test.sql`（43 件。`handle_star_acquisition` と `use_star_points`）と、`star_tables_write_lockdown.test.sql`（35 件。書き込み権限）の pgTAP がある（#1249）。キャッシュのサービス、交換の実行（確認ダイアログ・`use_star_points` の呼び出し）のテストは見当たらない |

### 3.9 適用の順と範囲外

- 適用済み（2026-11-05。マイグレーション `20261105120000_server_side_star_grant_and_lock_down_star_writes.sql`。#1249）。
- 適用の順: 先にマイグレーション、後にアプリのリリース。古い DB に新しいアプリを当てると、付与が失敗する。
- 古いアプリは、マイグレーション後も動く（`p_acquired_points` は無視され、サーバーの値で付与される）。
- 範囲外（別 Issue にする予定。未起票）:
    - 失効させる処理（`expiration_flag` を `true` にする処理。3.4）。
- 交換の必要スターの改ざん・端数・失効済みスターの消費は、#1257 で塞いだ（マイグレーション `20261119100000_use_star_points_master_price.sql`。本番へは未適用）。
    - 必要スターはマスタの値で決まり、`p_point_used` は、NULL・0 以下・マスタと違う値を拒否する。存在しない交換商品も拒否する。
    - 交換は `expiration_flag = false` の分だけを消費する（表示の保有スターと同じ範囲）。
    - 交換商品 ID 1 のマスタを、25 から 30 に揃えた（マスタが 25 の行だけを直す）。
    - 残る範囲外: 失効させる処理、アプリの交換候補をマスタから取得すること。
- 残るリスク（#1256 の独立レビュー。別 Issue で扱う）:
    - スター付与の上限は、1 日あたり（利用者ごと）を入れた（#1261。下の「付与の 1 日の上限」。本番へは未適用）。入れる前の見積もりは、アカウント 1 つで 1 日に数千 star（シードの最高額 580 円。本番の最高額は未確認）。
    - 上限はアカウント単位なので、アカウントを増やせば増える。登録の入口は閉じている（サインアップは無効。`createPreSignupUser` は `consume_rate_limit` で制限）が、IP の判定は未確認で、実質の上限は全体の 100 件/時間。1 日の上限は、アカウント 1 つあたりの最大を抑える（全体では、上限 × アカウント数）。
    - 頻度制限は、`orders` の UPDATE 権限が外れていること（#1214 の段階 2。本番の適用は未確認）に依存する。
- 注文の商品数と頻度は、上限を入れた（#1256。適用済み）。
    - 注文の商品数は合計 10 点まで、同じ利用者の注文は 1 時間に 3 件までに制限する。
    - 金額の上限は入れていない。商品数が 10 点までなので、1 回の注文の金額はマスタの最高額 × 10 に収まる。
- 付与の 1 日の上限（#1261。マイグレーション `20261118100000_cap_daily_star_grant.sql`。本番へは未適用）:
    - 利用者ごとに、日本時間の 1 日（0 時〜24 時）の付与の合計を **100 star** までにする。値は、プロダクトの担当者の判断（通常の利用は 1 日に数回の注文で収まり、交換の最大 400 点には 4 日かかる）。1 注文あたりの上限は、1 注文が 10 点までの制限で最大でも約 106 star のため、入れない。
    - 超える注文は、上限までの残りだけを付与する。残りが 0 のときは、0 star の行を記録する（再呼び出しで増えない）。戻り値は success のまま。アプリは変えない。
    - 同じ利用者の同時の呼び出しは、アドバイザリロックで直列にする。月次集計（`target_year_month`）は UTC のまま。
    - 値を変えるときは、`handle_star_acquisition` の `v_daily_cap` と、この節を直す。

## 6. 参考

- [0006: モバイルオーダー](0006-mobile-order.md)
- `supabase_schema/supabase/supabase_table_definitions.md`（テーブル定義。自動生成）
