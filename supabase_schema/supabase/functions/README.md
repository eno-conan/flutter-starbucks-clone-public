# Supabase Edge Functions 仕様書

このディレクトリには、Supabase Edge Functionsとして実装されたサーバーサイドロジックが含まれています。

## 📋 目次

- [Push通知機能 (pushNotify)](#push通知機能-pushnotify)
  - [概要](#概要)
  - [アーキテクチャ](#アーキテクチャ)
  - [Database Webhooksの設定](#database-webhooksの設定)
  - [動作フロー](#動作フロー)
  - [使用テーブル](#使用テーブル)
  - [通知内容](#通知内容)
  - [エラーハンドリング](#エラーハンドリング)
  - [トラブルシューティング](#トラブルシューティング)
- [メール送信機能 (sendMailRegisterUser)](#メール送信機能-sendmailregisteruser)
- [メールアドレス重複チェック (checkEmailExists)](#メールアドレス重複チェック-checkemailexists)
  - [概要](#概要-1)
  - [アーキテクチャ](#アーキテクチャ-1)
  - [動作フロー](#動作フロー-1)
  - [レート制限](#レート制限)
  - [使用テーブル・RPC](#使用テーブルrpc)
  - [リクエスト・レスポンス仕様](#リクエストレスポンス仕様)
  - [エラーハンドリング](#エラーハンドリング-1)
  - [デプロイ](#デプロイ)
- [ユーザー仮登録 (createPreSignupUser)](#ユーザー仮登録-createpresignupuser)
  - [概要](#概要-2)
  - [フロー](#フロー)
  - [レート制限](#レート制限-1)
  - [リクエスト・レスポンス](#リクエストレスポンス)
  - [エラー](#エラー)
  - [デプロイ](#デプロイ-1)
  - [適用順序](#適用順序)
- [本登録 (completeSignup)](#本登録-completesignup)
  - [概要](#概要-3)
  - [フロー](#フロー-1)
  - [エラー](#エラー-2)
  - [デプロイ](#デプロイ-2)
  - [適用順序](#適用順序-1)
- [店舗アカウント作成 (createStoreAccount)](#店舗アカウント作成-createstoreaccount)
- [会話注文の発話解釈 (orderAssistant)](#会話注文の発話解釈-orderassistant)

---

## Push通知機能 (pushNotify)

### 概要

商品受取準備完了時にユーザーのスマートフォンへPush通知を送信する機能です。

**主な用途:**
- 店舗での商品準備完了時の通知
- 受取番号の即時通知
- ユーザー体験の向上

**使用技術:**
- Supabase Database Webhooks
- Supabase Edge Functions (Deno runtime)
- Firebase Cloud Messaging (FCM)
- Google Auth Library for JWT認証

### アーキテクチャ

```
┌─────────────────┐
│  orders table   │  provided_status: pending → preparing
└────────┬────────┘
         │ UPDATE trigger
         │
         ▼
┌─────────────────────────┐
│ Database Webhook        │
└────────┬────────────────┘
         │ POST request
         │
         ▼
┌─────────────────────────┐
│ Edge Function           │
│ (pushNotify/index.ts)   │
└────────┬────────────────┘
         │
         ├─ 1. user_fcm_tokens からトークン取得
         │
         ├─ 2. is_notify フラグ確認
         │
         ├─ 3. Google JWT 認証
         │
         ▼
┌─────────────────────────┐
│ Firebase Cloud          │
│ Messaging (FCM)         │
└────────┬────────────────┘
         │
         ▼
┌─────────────────────────┐
│ ユーザーのデバイス      │
│ (Push通知表示)          │
└─────────────────────────┘
```

### Database Webhooksの設定

Webhook は**マイグレーションのトリガーで定義する**（Issue #1188。`20261031120000_define_database_webhook_triggers.sql`）。
`supabase db reset`・新規プロジェクト・preview branch でもトリガーは再現される。
ただし URL と `service_role` キーは環境ごとに違い、リポジトリに書けないため、**Vault への登録は環境ごとに必要**。
未登録のまま発火すると、更新自体は成功し、呼び出しだけ見送られる（Postgres のログに WARNING が出る）。通知やメールが来ないときは、まず Vault を確認する。

ダッシュボードの Webhook（`supabase_functions.http_request`）は、ヘッダーを SQL に直書きする作りで、`service_role` キーが Git に漏れる。
そこで専用のトリガー関数 `public.invoke_edge_function_webhook()` が Vault から値を読み、`pg_net` で POST する
（ペイロードは Database Webhook と同じ形 `type` / `table` / `schema` / `record` / `old_record` なので、Edge Function は変更していない）。

**このリポジトリが使う Webhook（全 2 件）:**

| 関数 | 対象テーブル | トリガー名 | イベント | HTTP | URL | 関数側の `verify_jwt` |
|---|---|---|---|---|---|---|
| `pushNotify` | `public.orders` | `trg_orders_update_push_notify` | `UPDATE` のみ | `POST` | `<supabase_url>/functions/v1/pushNotify` | `true`（`config.toml`） |
| `sendMailRegisterUser` | `public.pre_signup_users` | `trg_pre_signup_users_insert_send_mail` | `INSERT` のみ | `POST` | `<supabase_url>/functions/v1/sendMailRegisterUser` | `true`（`config.toml`） |

HTTP ヘッダー（`Authorization` の値が、関数の service_role キーと一致している必要がある。下記「呼び出し元の検証」）。タイムアウトは 5 秒:

```
Content-Type: application/json
Authorization: Bearer <Vault の service_role_key>
```

**呼び出し元の検証（Issue #1194）:** `verify_jwt = true` は、公開の anon キーの JWT も通す。
そこで、2 つの関数は入口（本文を読む前）で、`Authorization` の Bearer が、関数が持つ service_role キー
（Edge Function に自動で入る環境変数）と**完全一致**しなければ **401** で拒否する
（`pushNotify/serviceRoleAuth.ts`、`sendMailRegisterUser/serviceRoleAuth.ts`。同じ内容で、変更するときは両方を揃える）。
- JWT の中身（`role` など）は読まない。`role` を `service_role` と偽った JWT も、キーが一致しないので 401 になる。
  署名の検証をゲートウェイ（`verify_jwt`）に任せないため、`verify_jwt` の設定や `apikey` ヘッダーとの食い違いに依存しない。
- 新しい秘密情報は要らない。比較は SHA-256 に通してから行う（`exportArchiveToStorage/auth.ts` と同じ）。
- 拒否の応答は `{"error":"Unauthorized"}` のみ。ログの `outcome` は `unauthorized`（トークンは出さない）。
- **前提: Vault の `service_role_key` が、この環境変数と同じキーであること。** 通知・メールが届かず、ログに `unauthorized` が
  出るときは、Vault の値が古い・別のキー（anon など）でないか確認する。キーを更新したら Vault も更新する（下記）。
- 失敗は静かに起きる: 401 は `pg_net` の非同期呼び出しなので DB には伝わらず、`orders` / `pre_signup_users` の更新は成功し、通知とメールだけが止まる。
  **本番にデプロイしたあと（またはキーを変えたあと）は、実際のトリガー経由で 1 件発火させ、`net._http_response` の `status_code` が 401 でないことを確認する。**
  同じキーかどうかは、値を表示せずに確かめる（例: 関数側のログではなく、Vault 側で `length(decrypted_secret)` を見て、ダッシュボードの service_role キーの長さと比べる）。
- 将来、新形式のキー（`sb_secret_...`、JWT ではない）へ移行するときは、同じ変更の中で次の 3 点を確認する（いずれも公式ドキュメントでは未確認）:
  1. 関数が持つキー（環境変数）が、レガシーの JWT のままか、新形式になるか
  2. Vault の `service_role_key` を、その値と同じにする
  3. `verify_jwt = true` のゲートウェイが、JWT ではないキーを通すか。通さなければ `verify_jwt = false` にしてよい
     （この検証は JWT の中身も署名も見ず、キーとの完全一致だけで判定するので、`false` にしても安全性は変わらない。
     ただし `deploy-edge-functions.yml` が `--no-verify-jwt` を使わない方針のため、`config.toml` の `verify_jwt` を正とする）

**Vault のシークレット（環境ごとに登録）:**

| 名前 | 値 | 備考 |
|---|---|---|
| `supabase_url` | `https://<project-ref>.supabase.co` | 月次アーカイブ（`trigger_export_archive_to_storage`）と共用。登録済みなら不要 |
| `service_role_key` | `service_role` キー | このファイルにもリポジトリにも書かない |

```sql
-- SQL Editor で実行する（本番・新規プロジェクト）。キーは会話・コミット・ログに残さない
-- 1. 登録済みかを先に確認する（値は出さない）。登録済みの名前は create_secret が一意制約で失敗し、
--    失敗した文（キー入り）が Postgres のログに残りうる
SELECT name FROM vault.secrets WHERE name IN ('supabase_url', 'service_role_key');
-- 2. 無い名前だけ作る（supabase_url は月次アーカイブと共用。登録済みなら作らない）
SELECT vault.create_secret('https://<project-ref>.supabase.co', 'supabase_url');
SELECT vault.create_secret('<service_role キー>', 'service_role_key');
```

実行後は、SQL Editor のスニペット・履歴からキー入りの文を削除する。

- ローカルは `npm run db:reset`（`db:restore` も可）が `scripts/setupLocalVault.js` で登録する（接続先がローカル以外なら中断する）。URL は既定で `http://api.supabase.internal:8000`（`LOCAL_EDGE_URL` で変更できる）。
- 値を変えるときは `SELECT vault.update_secret(id, '<新しい値>')`（`id` は `SELECT id FROM vault.secrets WHERE name = '...'`）。
- **`service_role` キーを更新（ローテーション）したら、Vault の `service_role_key` も更新する。** 忘れると、Edge Function が 401 を返し続け、通知とメールが止まる（pg_net はリトライしない）。
- **ダッシュボードで同じ Webhook を作り直さない。** マイグレーションのトリガーと二重に発火する。変えたい設定はマイグレーションで直す。
- 旧ダッシュボード Webhook の削除は、対象テーブルの `pushNotify` / `sendMailRegisterUser` 宛てだけ（URL で判別）。別の関数宛ての Webhook は残り、適用時に NOTICE が出る。

**本番へ適用する手順（二重発火を防ぐ）:**

本番にはダッシュボードで作った Webhook が既にある。マイグレーションの中で、`orders` / `pre_signup_users` にある
`supabase_functions.http_request` のトリガーを削除してから新しいトリガーを作る（同じトランザクション）。
そのため、**適用の前に Vault へ登録しておく**。登録前に適用すると、既存の Webhook を消さずにエラーで中断する（何も変更されない）。

1. 現状の控え: `SELECT tgname, tgrelid::regclass FROM pg_trigger WHERE tgfoid = 'supabase_functions.http_request'::regproc;`
   （名前・テーブル・イベント・URL・タイムアウトを控え、上の表と食い違いが無いか見る。食い違いは Issue に残す。
   **ヘッダーは見ない・控えない**: `tgargs` や `pg_get_triggerdef` には旧 Webhook の `service_role` キーが入っており、ログ・Issue・会話に残る）
2. Vault に `supabase_url`・`service_role_key` を登録する（上の SQL）
3. マイグレーションを適用する（`db push`。適用は人が行う）
4. 確認: 上の `pg_trigger` のクエリが 0 件（旧 Webhook が消えた）、`trg_*` の 2 件が `pg_trigger` にある
5. 権限の確認: pg_net のキューにはキーと `record`（登録トークンを含む）が一時的に入る。`anon` / `authenticated` が読めないことを確かめる:
   `SELECT has_table_privilege('anon', 'net.http_request_queue', 'SELECT'), has_table_privilege('authenticated', 'net.http_request_queue', 'SELECT');`（両方 `false`）
6. 動作確認: 注文を `pending` → `preparing` に更新して通知が 1 回だけ届くこと。仮登録で登録メールが 1 通だけ届くこと。
   `net._http_response` で `status_code` を確認する（`SELECT id, status_code, content FROM net._http_response ORDER BY id DESC LIMIT 5;`）

- 絞り込みは、関数の中で行う。トリガー側に条件は不要:
  - `pushNotify`: `old_record.provided_status = 'pending'` かつ `record.provided_status = 'preparing'` のときだけ通知する（`pushNotify/index.ts`）。
    Issue #938 Step 2 で `provided_status` が `'0'`/`'1'` から `'pending'`/`'preparing'` に変わった。古い `'0'`→`'1'` を条件に書くと、通知が一切出なくなる。
  - `sendMailRegisterUser`: 絞り込みは無い。`record.token` を読んで登録メールを送る。`pre_signup_users` への INSERT は `createPreSignupUser`（service_role）だけが行う。
- テスト: `supabase/tests/database/database_webhook_triggers.test.sql`（`cd supabase_schema && npx supabase test db`）

### 動作フロー

```mermaid
sequenceDiagram
    participant Store as 店舗システム
    participant DB as Supabase Database
    participant Webhook as Database Webhook
    participant EdgeFunc as Edge Function
    participant FCM as Firebase FCM
    participant User as ユーザーデバイス

    Store->>DB: RPC update_store_order_status（pending → preparing）
    DB->>Webhook: トリガー発火 (provided_status: pending→preparing)
    Webhook->>EdgeFunc: POST /pushNotify (WebhookPayload)

    EdgeFunc->>DB: SELECT from user_fcm_tokens
    DB-->>EdgeFunc: fcm_token, is_notify

    alt is_notify = 0
        EdgeFunc-->>Webhook: 200 (Notify flag is off)
    else is_notify = 1
        EdgeFunc->>EdgeFunc: JWT認証トークン生成
        EdgeFunc->>FCM: POST /messages:send
        FCM-->>EdgeFunc: 200 OK
        FCM->>User: Push通知配信
        EdgeFunc-->>Webhook: 200 (Success)
    end
```

**ステップ詳細:**

1. **トリガー発火条件**
   - `orders.provided_status` が `pending`（未受付）から `preparing`（準備完了）に更新された時のみ

2. **FCMトークン取得**
   ```typescript
   const { data } = await supabase
     .from('user_fcm_tokens')
     .select('fcm_token, is_notify')
     .eq('user_id', payload.record.user_id)
     .single()
   ```

3. **通知フラグ確認**
   - `is_notify = 0`: 通知OFF → 処理終了 (200レスポンス)
   - `is_notify = 1`: 通知ON → FCM送信へ進む

4. **JWT認証**
   - Google Service Accountを使用してアクセストークンを取得
   - スコープ: `https://www.googleapis.com/auth/firebase.messaging`

5. **FCMメッセージ送信**
   ```typescript
   {
     message: {
       token: fcmToken,
       notification: {
         title: `【受取番号:${pickup_number}】`,
         body: '商品のご用意ができました!お待ちしております'
       },
       data: {
         order_id: order_id
       }
     }
   }
   ```

### 使用テーブル

#### ordersテーブル

注文情報を管理するテーブル。

| カラム名 | 型 | 説明 |
|----------|-----|------|
| id | uuid | 主キー |
| user_id | uuid | ユーザーID (外部キー) |
| order_id | text | 注文ID |
| pickup_number | text | 受取番号 (通知タイトルに表示) |
| provided_status | text | 提供状態 ('0': 準備中, '1': 準備完了) |
| created_at | timestamp | 作成日時 |
| updated_at | timestamp | 更新日時 |
| store_number | text | 店舗番号 |
| order_type | integer | 注文タイプ |
| usage | integer | 利用区分 |
| payment_method | text | 支払い方法 |
| price_with_tax | numeric | 税込価格 |
| price_without_tax | numeric | 税抜価格 |

**トリガー条件:**
```sql
provided_status: '0' → '1'
```

#### user_fcm_tokensテーブル

ユーザーのFCMトークンと通知設定を管理するテーブル。

| カラム名 | 型 | 説明 |
|----------|-----|------|
| user_id | uuid | ユーザーID (主キー・外部キー) |
| fcm_token | text | Firebase Cloud Messagingトークン |
| is_notify | integer | 通知ON/OFF (0: OFF, 1: ON) |
| created_at | timestamp | 作成日時 |
| updated_at | timestamp | 更新日時 |

**is_notifyフラグ:**
- `0`: 通知OFF（ユーザーが通知を無効化）
- `1`: 通知ON（通知を送信）

### 通知内容

#### 通知タイトル
```
【受取番号:{pickup_number}】
```

例: `【受取番号:A-001】`

#### 通知本文
```
商品のご用意ができました!お待ちしております
```

#### データペイロード
```json
{
  "order_id": "order_20240101_123456"
}
```

アプリ側で注文詳細画面への遷移などに使用可能。

### エラーハンドリング

#### 1. FCMトークンが存在しない

**条件:**
```typescript
if (data == null)
```

**レスポンス:**
```
Status: 404 Not Found
Body: "No data found"
```

**ログ出力:**
```typescript
console.warn('fcm_token is null');
```

**原因:**
- ユーザーがアプリを一度もインストールしていない
- FCMトークン登録処理が未完了
- user_fcm_tokensテーブルにレコードが存在しない

**対処:**
- アプリ側でFCMトークン登録処理を実行
- 初回起動時に自動登録する仕組みを確認

#### 2. 通知フラグがOFF

**条件:**
```typescript
if (isNotify == 0)
```

**レスポンス:**
```
Status: 200 OK
Body: "Notify flag is off"
```

**動作:**
- 通知は送信されない
- 正常終了として扱われる

**原因:**
- ユーザーがアプリ内設定で通知をOFFにしている

#### 3. FCM送信エラー

端末ごとに結果を分けて扱う（`pushNotify/fcmResult.ts`）。

| 結果 | 条件 | 動作 |
|---|---|---|
| 送信成功 | FCM が 2xx | 何もしない |
| 無効なトークン | HTTP 404 かつ `details[].errorCode` が `UNREGISTERED` | その端末の `fcm_token` を `NULL` にする（行は残す。`is_notify` は維持）。リクエストは失敗にしない |
| 失敗 | 上記以外（INVALID_ARGUMENT・認証エラー・5xx・ネットワークエラーなど） | トークンは触らない。1 件でもあれば**500** を返す |

- 無効なトークンを空にするのは、アプリの `clearFcmToken` と同じ考え方。行を消すと `is_notify`（端末の通知設定）も消えるため。
  送信に使ったトークンと同じ値のときだけ更新するので、端末が直後に登録し直した新しいトークンは消えない。
- 404 だけでは無効と決めない（プロジェクト設定の誤りでも 404 になり、全員のトークンを消してしまうため）。
- 以前は、2xx 以外で例外を投げていた。アプリの再インストールで残った古い行が 1 件でもあると、
  他の端末に送れていても毎回 500 になっていた（Issue #1188 の本番確認で発覚）。
- ログ（`outcome`）: `done` / `fcm_failed` / `token_clear_failed`。トークン・利用者 ID は出さない。

**原因:**
- 無効なFCMトークン（トークン期限切れ、アプリ再インストール）
- Firebase側のエラー
- ネットワークエラー

**対処:**
- `outcome` が `fcm_failed` のとき、ログの `fcmStatus` と `fcmErrorCode` を確認
- 無効なトークンは自動で空になる。端末側は、アプリを開けば登録し直される

#### 4. 条件不一致

**条件:**
```typescript
// provided_status が 0→1 以外の更新
if (!(payload.old_record.provided_status == '0' && payload.record.provided_status == '1'))
```

**レスポンス:**
```
Status: 200 OK
Body: {}
```

**動作:**
- 何もせずに正常終了

### トラブルシューティング

#### 通知が届かない場合のチェックリスト

1. **Database Webhookの動作確認**
   ```sql
   -- Webhookログを確認（Supabaseダッシュボード > Database > Webhooks）
   -- 実行履歴、ステータスコード、エラーメッセージを確認
   ```

2. **FCMトークンの存在確認**
   ```sql
   SELECT * FROM user_fcm_tokens WHERE user_id = '<user_id>';
   ```
   - `fcm_token`が存在するか
   - `is_notify = 1`になっているか

3. **Edge Functionのログ確認**
   - Supabaseダッシュボード > Edge Functions > pushNotify
   - ログで以下を確認:
     - `fcm_token is null` が出ていないか
     - `Notify flag is off` が出ていないか
     - FCMのエラーレスポンス

4. **provided_statusの更新確認**
   ```sql
   -- ordersテーブルの更新履歴を確認
   SELECT user_id, order_id, provided_status, updated_at
   FROM orders
   WHERE user_id = '<user_id>'
   ORDER BY updated_at DESC
   LIMIT 5;
   ```
   - `provided_status`が`0`→`1`に正しく更新されているか

5. **FCMトークンの有効性確認**
   - Firebase Console > Cloud Messaging
   - テストメッセージ送信で有効性を確認

#### よくあるエラーと対処法

| エラーメッセージ | 原因 | 対処法 |
|------------------|------|--------|
| `No data found` | FCMトークンが登録されていない | アプリ側でFCMトークン登録処理を実行 |
| `Notify flag is off` | ユーザーが通知をOFF | 正常動作（通知しない） |
| `Invalid registration token` | FCMトークンが無効 | アプリ再起動時にトークン再取得・再登録 |
| `Authentication error` | JWT認証失敗 | `supabase secrets list` で `FIREBASE_SERVICE_ACCOUNT` の登録を確認 |
| Webhook not triggered | 条件不一致またはWebhook設定ミス | Webhook条件式とDatabase設定を確認 |

#### デバッグ手順

1. **手動でWebhookをトリガー**
   Integgrations > Database Webhooks
   ```sql
   UPDATE orders
   SET provided_status = '1'
   WHERE order_id = '<test_order_id>' AND provided_status = '0';
   ```

2. **Edge Functionを直接呼び出し**
   ```bash
   curl -X POST https://<project-ref>.supabase.co/functions/v1/pushNotify \
     -H "Authorization: Bearer <service_role_key>" \
     -H "Content-Type: application/json" \
     -d '{
       "type": "UPDATE",
       "table": "orders",
       "record": {
         "user_id": "<user_id>",
         "order_id": "<order_id>",
         "pickup_number": "A-001",
         "provided_status": "1"
       },
       "old_record": {
         "provided_status": "0"
       }
     }'
   ```

3. **FCMに直接メッセージ送信**
   - Firebase Console > Cloud Messaging > Send test message
   - FCMトークンを入力してテスト送信

---

## メール送信機能 (sendMailRegisterUser)

**現在準備中**

ユーザー登録時の確認メール送信機能の仕様を記載予定。

起動は Database Webhook（`pre_signup_users` への INSERT）。Webhook の設定は
[Database Webhooksの設定](#database-webhooksの設定) の表を参照。

---

## メールアドレス重複チェック (checkEmailExists)

### 概要

仮会員登録フォームで入力されたメールアドレスが既に登録済みかどうかをチェックする機能です。

**主な用途:**
- 仮会員登録画面（`pre_signup.dart`）からの呼び出し
- `pre_signup_users` テーブルおよび `auth.users` の両方を対象に重複確認
- IPベースのレート制限で連続送信を防止

**認証方式:**
- `config.toml` の `[functions.checkEmailExists] verify_jwt = false`（JWT なしで呼び出し可能）
- Flutter 側から `supabase.functions.invoke('checkEmailExists', ...)` で直接呼び出す

### アーキテクチャ

```
┌─────────────────────────────────┐
│  Flutter (pre_signup.dart)      │
│  supabase.functions.invoke(     │
│    'checkEmailExists',          │
│    body: { email: '...' }       │
│  )                              │
└────────────────┬────────────────┘
                 │ POST (no JWT)
                 ▼
┌─────────────────────────────────┐
│ Edge Function                   │
│ (checkEmailExists/index.ts)     │
└────────────────┬────────────────┘
                 │
                 ├─ 1. Body読み取り (email バリデーション)
                 │
                 ├─ 2. IPハッシュ生成 (SHA-256)
                 │
                 ├─ 3. レート制限チェック
                 │      email_check_rate_limits テーブル
                 │
                 ├─ 4. リクエスト記録 (rate_limits INSERT)
                 │
                 ├─ 5. 古いレコード削除 (best effort)
                 │
                 └─ 6. RPC呼び出し
                        check_signup_email_exists(input_email)
                              │
                              ▼
                    { exists: boolean }
```

### 動作フロー

```mermaid
sequenceDiagram
    participant App as Flutter App
    participant EF as Edge Function
    participant DB as Supabase DB

    App->>EF: POST /checkEmailExists { email }
    EF->>EF: Body読み取り・バリデーション
    EF->>EF: IPハッシュ生成 (SHA-256)
    EF->>DB: RPC consume_rate_limit(ip_hash, 5, 300)（集計と記録をアトミックに）
    DB-->>EF: true / false

    alt false (レート制限超過)
        EF-->>App: 429 { error: "Too many requests" }
    else true
        EF->>DB: RPC check_signup_email_exists(email)
        DB-->>EF: exists (boolean)
        EF-->>App: 200 { exists: true/false }
    end
```

### レート制限

同一IPアドレスからの過剰なリクエストを防ぐためにレート制限を設けています。

| 項目 | 値 |
|------|-----|
| 最大リクエスト数 | 5回 |
| ウィンドウ幅 | 5分 |
| キー | IPアドレスの SHA-256 ハッシュ |
| 超過時のレスポンス | 429 Too Many Requests |
| 判定 | RPC `consume_rate_limit`（アトミック。Issue #1146）。RPC が失敗したら 503 で通さない（fail-closed） |
| クリーンアップ | `cleanup_email_check_rate_limits`（cron）に任せる |

IPアドレスは `cf-connecting-ip`（無ければ `x-forwarded-for` の先頭）から取得し、SHA-256 でハッシュ化して保存（プライバシー保護）。

### 使用テーブル・RPC

#### email_check_rate_limits テーブル

レート制限のリクエスト履歴を管理するテーブル。

| カラム名 | 型 | 説明 |
|----------|-----|------|
| id | uuid | 主キー (自動生成) |
| ip_hash | text | IPアドレスの SHA-256 ハッシュ |
| created_at | timestamptz | リクエスト日時 |

#### check_signup_email_exists RPC

メールアドレスの重複を判定する PostgreSQL 関数。実行できるのは `service_role` だけ（`PUBLIC` / `anon` / `authenticated` は不可。Issue #1141）。

```sql
-- 呼び出し例
SELECT check_signup_email_exists('user@example.com');
-- 戻り値: boolean (true = 登録済み)
```

`pre_signup_users` テーブルおよび `auth.users` を対象に重複確認。
詳細は `supabase_schema/supabase/migrations/` 内の対応マイグレーションを参照。

### リクエスト・レスポンス仕様

#### リクエスト

```
POST /functions/v1/checkEmailExists
Content-Type: application/json
```

```json
{
  "email": "user@example.com"
}
```

#### レスポンス一覧

| ステータス | ボディ | 説明 |
|-----------|--------|------|
| 200 | `{ "exists": false }` | 未登録メール（登録可能） |
| 200 | `{ "exists": true }` | 登録済みメール |
| 400 | `{ "error": "Invalid request" }` | `email` パラメータ不正 |
| 405 | `Method not allowed` | POST 以外のメソッド |
| 429 | `{ "error": "Too many requests" }` | レート制限超過 |
| 500 | `{ "error": "Internal server error" }` | RPC 実行エラー |
| 503 | `{ "error": "Service unavailable" }` | レート制限の RPC の失敗（fail-closed） |

### エラーハンドリング

#### Flutter 側 (`pre_signup.dart`)

| 戻り値 | 意味 | Flutter の動作 |
|--------|------|----------------|
| `true` | ユニーク（未登録） | メール送信 → 完了画面へ遷移 |
| `false` | 登録済み | 「既に登録されています」ダイアログ表示 |
| `null` | サーバーエラー / レート制限 | 「しばらく時間をおいて…」ダイアログ表示 |

`response.data` が `Map<String, dynamic>` 以外（`String` 等）で返った場合も
`jsonDecode` でフォールバック処理し、型エラーによる誤判定を防いでいる。

### デプロイ

```bash
# verify_jwt は config.toml の [functions.checkEmailExists] で管理する（false）。
# CLI フラグは config.toml を上書きするため付けない。
supabase functions deploy checkEmailExists

# デプロイ確認
supabase functions list
```

#### ログ確認

Supabase Dashboard > Edge Functions > checkEmailExists > **Logs** タブで以下を確認:

```
[checkEmailExists] called with email: xxx@xxx.com
[checkEmailExists] result: exists = false
```

エラー発生時:
```
[checkEmailExists] Invalid request body: ...
[checkEmailExists] Rate limit table error (continuing): ...
[checkEmailExists] Rate limit exceeded for ip_hash: xxxxxxxx
[checkEmailExists] RPC error: ...
```

---

## ユーザー仮登録 (createPreSignupUser)

### 概要

仮会員登録（`pre_signup_users` への INSERT）をサーバー側で行う関数です（Issue #1094）。
従来はアプリが anon で直接 INSERT しており、誰でも任意のメール・トークンを書けた。
この関数経由にし、**トークンはサーバー側で生成**する。

- `verify_jwt = false`（未ログインの利用者が呼ぶ）。代わりに関数内でレート制限を行う
- 登録メール（トークン入り URL）は、INSERT を契機に Database Webhook（`sendMailRegisterUser`）が送る。
  トークンはメールにしか載せない。**レスポンスにトークンやメールを含めない**
  （含めると、他人のメールで仮登録してそのトークンで本登録できてしまう）
- 実装は `createPreSignupUser/index.ts`（副作用）と `contract.ts`（検証・トークン生成・レート判定。`cpsu:test` でテスト）

### フロー

1. 入力検証: `email` を trim + 小文字化し、128 文字以内かつ DB の CHECK と同じ正規表現に合うか（不正は 400）
2. IP 単位のレート制限（超過 429、RPC の失敗は 503）
3. 全体のレート制限（超過 429、RPC の失敗は 503）
4. 登録済み確認: RPC `check_signup_email_exists`（true なら 409、RPC エラーは 500）
4'. メール単位のレート制限（超過 429、RPC の失敗は 503）
5. INSERT: `{ token, email }` を service_role で挿入（`expires_at` は DB トリガー）。
   トークンの一意制約違反（23505）は新しいトークンで最大 3 回まで試す。他の失敗は 500
6. 201 `{ "status": "created" }`

トークンは Web Crypto の `getRandomValues` から 62 文字 `[a-zA-Z0-9]` の 32 桁。
剰余バイアスを避けるため 248 以上のバイトは捨てる（棄却法）。

### レート制限

判定は RPC `consume_rate_limit(p_key, p_max, p_window_seconds)`（Issue #1146）。キーごとに
`pg_advisory_xact_lock` で直列化し、集計と記録を 1 トランザクションで行う（並行リクエストが上限を超えて通り抜けない）。
上限未満なら 1 件記録して true、以上なら記録せずに false。`service_role` だけが実行できる。

| 種別 | キー（SHA-256 の入力） | 上限 | ウィンドウ | 超過時 |
|---|---|---|---|---|
| IP 単位 | `pre_signup:ip:<IP>` | 5 件 | 5 分 | 429 + `Retry-After: 300` |
| 全体 | `pre_signup:global` | 100 件 | 60 分 | 429 + `Retry-After: 3600` |
| メール単位 | `pre_signup:email:<正規化したメール>` | 3 件 | 60 分 | 429 + `Retry-After: 3600` |

- IP は `cf-connecting-ip` を優先し、無ければ `x-forwarded-for` の先頭。前者に実際のクライアント IP が入るのは、
  Supabase コミュニティでの報告（supabase/discussions #34647）に基づく。**公式ドキュメントでの保証は未確認**で、
  後者はクライアントが指定できる可能性がある。そのため全体の上限で送信メールの総量を抑える。
  どちらを使ったかはログ（`client_ip_source`）に出るので、本番で確認する
- メールの正規化: `+` 以降を除く。Gmail（`googlemail.com` を含む）はドットも除く
- 名前空間により、`checkEmailExists`（生の IP のハッシュ）と枠を共有しない
- 集計・記録に失敗したときは通さず 503（fail-closed）
- 古い `email_check_rate_limits` の掃除はこの関数では行わない（`cleanup_email_check_rate_limits` に任せる）
- 登録済みのメールは 409 を返し、メール単位の枠を消費しない

### リクエスト・レスポンス

```
POST /functions/v1/createPreSignupUser
Content-Type: application/json

{ "email": "user@example.com" }
→ 201 { "status": "created" }
```

### エラー

| ステータス | ボディ | 説明 |
|---|---|---|
| 400 | `{ "error": "Invalid request" }` | `email` が文字列でない・形式不正・128 文字超 |
| 405 | `Method not allowed` | POST 以外 |
| 409 | `{ "error": "Email already registered" }` | 登録済み |
| 429 | `{ "error": "Too many requests" }` + `Retry-After` | IP またはメール単位の上限超過 |
| 500 | `{ "error": "Server misconfigured" }` | `SUPABASE_URL` / `SUPABASE_SERVICE_ROLE_KEY` が無い |
| 500 | `{ "error": "Internal server error" }` | RPC エラー・INSERT 失敗（トークン衝突の再試行超過を含む） |
| 503 | `{ "error": "Service unavailable" }` | レート制限の集計・記録の失敗 |

ログは `{ fn, requestId, outcome, ... }` のみ。メール・トークン・本文・生の IP は出さない。DB エラーは `code` だけ出す。

### デプロイ

```bash
# verify_jwt は config.toml の [functions.createPreSignupUser] で管理する（false）。
supabase functions deploy createPreSignupUser

# テスト（Node 22.6 以上）
cd supabase_schema && npm run cpsu:test
```

### 適用順序

**レート制限の RPC（`20261026120000_add_rpc_consume_rate_limit.sql`）を、この関数と `checkEmailExists` のデプロイより先に適用する**
（先にデプロイすると、RPC が無く 503 になり、仮登録・メール重複チェックが全て止まる）。

旧アプリは anon で `pre_signup_users` を直接 SELECT / INSERT（`.insert().select()`）するため、
**DB のロックダウンマイグレーションより先に、この関数と RPC `get_pre_signup_user_by_token` を使う新アプリを配布する**。

1. `20261024120000_add_rpc_get_pre_signup_user_by_token.sql` と、この関数のデプロイ
   （RPC の追加、`set_expires_at` トリガーの強化、異常行の削除、SELECT / INSERT 以外のテーブル権限の剥奪。
   旧アプリは SELECT と INSERT しか使わないので壊れない。削除した異常行の件数は `RAISE NOTICE` として `db push` のログに出る）
2. 新アプリの配布（旧アプリの利用が十分に減るまで待つ）
3. `20261024120100_lock_down_pre_signup_users.sql`（anon・authenticated の全権限の剥奪とポリシーの全削除）

1 の適用後も、3 までは anon の SELECT / INSERT が残る。全行の email・token の漏洩と、直接 INSERT による
メール爆撃は継続するので、新アプリの普及後は速やかに 3（統合 M2）を適用する。
3 を適用した時点で、旧アプリは本登録（token での SELECT）と仮登録（INSERT の RETURNING が SELECT 権限を要する）の
両方が失敗する。暫定で INSERT だけ残す中間状態は作らない（旧アプリの救済にならず、攻撃面だけが残るため）。

---

## 本登録 (completeSignup)

### 概要

本登録（アカウント作成）をサーバー側で行う関数です（Issue #1145）。
従来はアプリが Supabase Auth の `signUp` を直接呼んでおり、`signUp` 自体は仮登録トークンを検証しないため、
`anon` キーだけで任意のメールアドレスのアカウントを先取り登録できた。
この関数経由にし、`[auth.email] enable_signup = false` でクライアントからの signUp を止める。

- `verify_jwt = false`（未ログインの利用者が呼ぶ）。代わりに関数内で仮登録トークンを検証する
- アカウントのメールアドレスは**トークンの行から取る**（リクエストで指定させない）
- メール確認の設定（`enable_confirmations`）に依存しない。`admin.createUser` に `email_confirm: true` を渡す
- 実装は `completeSignup/index.ts`（副作用）と `contract.ts`（検証。`cs:test` でテスト）

### フロー

1. 入力検証: `token`（6〜64 文字の半角英数字・ハイフン・アンダースコア）と `password`（6〜20 文字。小文字・大文字・数字または記号を含む）。会員情報（`profile` / `mailSettings`）を受け取ったときは、その検証も行う。不正は 400
2. `pre_signup_users` を `token` で検索し、`expires_at` が現在より後の行だけを使う。無効・期限切れ・不明は区別せず 410
3. `auth.admin.createUser({ email, password, email_confirm: true })`。登録済みは 409
4. 会員情報を受け取ったときだけ、`user_profile_details` と `user_mail_settings` に保存する（`user_id` は 3 で作ったアカウントの ID）。いずれかが失敗したら、`auth.admin.deleteUser` でアカウントを削除して 500 を返す。2 つのテーブルの行は `auth.users` の削除に連動して消える。**トークンは消さない**ので、同じ URL でやり直せる
5. `pre_signup_users` の行を削除（トークンの使い捨て）。削除に失敗しても、同じメールは 3 で 409 になるため再利用できない
6. 201 `{ "status": "created", "memberSaved": <会員情報をサーバーが保存したか> }`（アプリはその後 `signInWithPassword` でログインする）

- 旧アプリは `token` と `password` だけを送る。このとき 4 は行わず、`memberSaved` は `false`。会員情報はクライアントが保存する（従来どおり）
- 新アプリが `memberSaved: false` を受け取ったら、この関数が会員情報に未対応の古い版のまま。ログに警告を出す

### リクエスト・レスポンス

```
POST /functions/v1/completeSignup
Content-Type: application/json

{
  "token": "<登録用 URL のトークン>",
  "password": "<パスワード>",
  "profile": {
    "birthday": "1990-01-01",
    "sex": 1,
    "teleNum": "09012345678",
    "postalCode": "150-0001",
    "prefectureId": 13,
    "address1": "渋谷区",
    "address2": null
  },
  "mailSettings": {
    "isSendRelatedRewards": true,
    "isSendAdvanceProductAnnounce": false,
    "isHtmlMail": true
  }
}
→ 201 { "status": "created", "memberSaved": true }
```

- `profile` と `mailSettings` は、2 つとも指定するか、2 つとも省略する（片方だけは 400）
- `userId` は受け付けない（指定しても無視する）

| 項目 | 検証 |
|---|---|
| `birthday` | `YYYY-MM-DD`。実在する日付で、1900 年以降、今日以前 |
| `sex` | 0〜3 の整数 |
| `teleNum` | 数字のみ、1〜12 桁 |
| `postalCode` | `NNN-NNNN` |
| `prefectureId` | 1〜47 の整数 |
| `address1` / `address2` | 省略・`null`・空文字は `null`。文字列は 200 文字まで。DB の text 列に保存できない文字（NUL、孤立サロゲート）は 400。検証を通った値が DB で拒否されると、保存の失敗 → アカウントの作成と削除を繰り返せてしまうため、DB が拒否する値は検証で弾く |
| `mailSettings` の 3 項目 | すべて boolean |

### エラー

| ステータス | ボディ | 説明 |
|---|---|---|
| 400 | `{ "error": "Invalid request" }` | 形式不正・パスワード要件違反・会員情報の検証エラー |
| 405 | `Method not allowed` | POST 以外 |
| 409 | `{ "error": "Email already registered" }` | 登録済み |
| 410 | `{ "error": "Invalid or expired token" }` | 無効・期限切れ・不明（区別しない） |
| 500 | `{ "error": "Server misconfigured" }` | `SUPABASE_URL` / `SUPABASE_SERVICE_ROLE_KEY` が無い |
| 500 | `{ "error": "Internal server error" }` | 検索・作成・会員情報の保存の失敗。保存の失敗ではアカウントを削除し、トークンは残す |

ログは `{ fn, requestId, outcome, ... }` のみ。メール・トークン・パスワード・本文は出さない。

- 会員情報の保存の失敗は `outcome: save_member_error`（`code` は `profile:<Postgres のコード>` か `mail_settings:<コード>`）
- アカウントの削除（巻き戻し）にも失敗したときは `outcome: rollback_error`。アカウントだけが残り、同じメールでの再試行は 409 になる。ログから手で復旧する

### デプロイ

```bash
# verify_jwt は config.toml の [functions.completeSignup] で管理する（false）。
supabase functions deploy completeSignup

# テスト（Node 22.6 以上）
cd supabase_schema && npm run cs:test
```

### 適用順序

旧アプリは `signUp` を直接呼ぶため、**`enable_signup = false` の適用（本番は Auth 設定の
"Allow new users to sign up"）より先に、この関数をデプロイし、これを使う新アプリを配布する**。
適用後は旧アプリの本登録が失敗する。

- 会員情報をサーバーで保存する版（Issue #1096）も、**新アプリの配布より先にデプロイする**。新アプリは会員情報の INSERT をクライアントから行わないため、古い版のままだと会員情報が保存されない
- 旧アプリ（会員情報を送らない）は、新しい版でも従来どおり動く

## 店舗アカウント作成 (createStoreAccount)

### 概要

管理者が、メール・店舗番号・初期パスワードで店舗アカウント（auth ユーザー + `store_profiles` の行）を作る関数です。
これまでは手作業の SQL で `store_profiles` を足していた。

- `verify_jwt = true`。ただし匿名キーのトークンも通るため、関数内で `auth.getUser(token)` により検証する（JWT の claim は自分で読まない）
- 権限は `app_metadata.role = 'store_admin'` で判定する。`user_metadata` は利用者が書き換えられるので見ない
- 作るユーザーに `app_metadata` は付けない（この関数で管理者は作れない）
- 実装は `createStoreAccount/index.ts`（副作用）と `contract.ts`（検証・分類。`contract_test.ts` でテスト）

### フロー

1. POST 以外は 405。`SUPABASE_URL` / `SUPABASE_SERVICE_ROLE_KEY` が無ければ 500
2. `Authorization: Bearer` のトークンを `auth.getUser` で検証。無い・無効は 401、Auth サーバーに届かない（例外）は 503
3. 管理者でなければ 403
3-2. 管理者でも、`auth.getClaims`（署名を検証した claim）の `aal` が `aal2` でなければ 403 `MFA required`（パスワードだけのセッションは `aal1`）。取得の失敗は 401、例外は 503
4. レート制限（RPC `consume_rate_limit`。キーは管理者ごと、1 時間 20 件）。超過は 429 + `Retry-After`、RPC の失敗は 503（fail-closed）
5. 入力検証。不正は 400 `Invalid request`
6. `stores` に店舗番号があるか確認。無ければ 400 `Unknown store`（ユーザーを作る前に確認する）
7. `confirmDuplicate` が `true` でないとき、その店舗番号の `store_profiles` の行があれば 409 `Store already has account`（**何も作らない**）
8. `auth.admin.createUser({ email, password, email_confirm: true })`。`email_exists` は 409 `Email already exists`、それ以外は 500
9. `store_profiles` に `{ store_number, user_id }` を insert。失敗したら `deleteUser` で巻き戻す。`23503` は 400 `Unknown store`、それ以外（`23505` を含む）は 500。`23505` は `user_id` の重複で、`store_number` には一意制約が無く、新規ユーザーでは起きないため 409 にしない
10. 201 `{ "status": "created" }`

### リクエスト・レスポンス

```
POST /functions/v1/createStoreAccount
Authorization: Bearer <ログイン中の access token>
Content-Type: application/json

{ "email": "store@example.com", "storeNumber": "0011", "password": "<初期パスワード>", "confirmDuplicate": false }
→ 201 { "status": "created" }
```

| 項目 | 検証 |
|---|---|
| `email` | trim して小文字化。254 文字以下の簡易な形式チェック |
| `storeNumber` | **文字列で** 半角数字 4 桁（数値・3 桁・5 桁・全角数字は不正） |
| `password` | 6〜20 文字。小文字・大文字・数字または記号を含む（`completeSignup` と同じ要件を複製） |
| `confirmDuplicate` | 省略可（省略時は `false`）。boolean のみ（文字列 `"true"` などは不正） |

### エラー

| ステータス | ボディ | 説明 |
|---|---|---|
| 400 | `{ "error": "Invalid request" }` | 本文が不正 |
| 400 | `{ "error": "Unknown store" }` | `stores` に店舗番号が無い（`store_profiles` insert の FK 違反でも同じ） |
| 401 | `{ "error": "Unauthorized" }` | トークンが無い・無効 |
| 403 | `{ "error": "Forbidden" }` | 管理者でない |
| 403 | `{ "error": "MFA required" }` | 管理者だが、認証アプリでの確認（MFA）が済んでいない（`aal` が `aal2` でない） |
| 405 | `{ "error": "Method not allowed" }` | POST 以外 |
| 409 | `{ "error": "Store already has account" }` | 店舗に既にアカウントがあり、`confirmDuplicate` が `true` でない |
| 409 | `{ "error": "Email already exists" }` | メールが登録済み |
| 429 | `{ "error": "Too many requests" }` | レート制限（`Retry-After` 付き） |
| 500 | `{ "error": "Server misconfigured" }` / `{ "error": "Internal error" }` | 環境変数が無い / 想定外（`store_profiles` insert の `23505` を含む。巻き戻しは行う） |
| 503 | `{ "error": "Service unavailable" }` | `getUser` の例外、レート制限 RPC の失敗 |

ログは `{ fn, requestId, outcome, ... }` のみ。メール・利用者 ID・店舗番号・パスワード・トークンは出さない。

- 巻き戻し（`deleteUser`）にも失敗したときは `outcome: rollback_error`。`store_profiles` の無いユーザーが残るので、Dashboard の Authentication > Users で作成日時から探して削除する

### 管理者の MFA（TOTP）と復旧（#1205）

管理者のセッションが盗まれても店舗アカウントを作れないよう、`createStoreAccount` は MFA を済ませたセッション（`aal2`）だけを通す。画面で促すだけでは防御にならないため、関数が確かめる。

- 登録: 店舗側の設定 > 「店舗アカウントを追加」> 「認証アプリで確認する」> 「登録を始める」。認証アプリ（Google Authenticator など）に渡す方法は 3 つある。
    - 「認証アプリで開く」: `otpauth://` の URI を開く。**実機で認証アプリが開くかは未確認**。
    - シークレットをコピーして、認証アプリの「セットアップキーを入力」に貼る。スマホ 1 台で完結する、確実な経路。
    - QR を別の端末の認証アプリで読み取る（パソコン・タブレットで登録するとき用。同じスマホの画面の QR は、そのスマホでは読み取れない）。
- 検証: 管理者がログインした直後に、6 桁のコードを入れる画面へ進む。済むとセッションが `aal2` になる。
- 本番の設定: Dashboard の Authentication の MFA で、TOTP が `Enabled` であることを 2026-11-02 に確認済み。Pro プランが要るのは SMS MFA だけで、TOTP には要らない（Dashboard に「SMS MFA is only available on the Pro Plan and above」と表示される）。ローカルは `config.toml` の `[auth.mfa.totp]` を有効にしてある。
- 管理者以外（店舗アカウント・利用者）は、MFA を求めない。

**既知の限界: 初回の登録は、パスワードだけ（`aal1`）でできる**

認証アプリを一つも登録していない管理者は、Supabase Auth の仕様で、`aal1` のまま最初の因子を登録できる（`aal2` を求められるのは、検証済みの因子が既にあるとき。独立レビューが gotrue の `internal/api/mfa.go` を読んで指摘した。実際の gotrue での動作確認は未実施）。そのため、管理者のパスワードを知る人が、本人より先に自分の認証アプリを登録すると、`aal2` を得られる。守れるのは、登録済みの管理者だけである。

- 運用で塞ぐ: `app_metadata.role = 'store_admin'` を付与したら、**すぐに本人が登録する**。付与から登録までの間は、上の穴が開いている。
- 既存の管理者がいるなら、この変更をデプロイしたら、すぐ全員が登録する。
- 登録のあとは、検証済みの因子が本人のものだけであることを、Admin API の `auth.admin.mfa.listFactors` で確かめる（見覚えのない因子があれば削除する）。
- 根本的に塞ぐ案（登録済みの因子が無い管理者は `aal2` でも通さない、役割の付与より前に因子を登録させる、など）は、実装していない。必要なら別の Issue にする。
- `/admin_mfa` の画面は、管理者かどうかを見ない。管理者以外が自分の因子を登録しても、`createStoreAccount` を通る条件は増えない（権限は `app_metadata.role` で別に判定する）。

**認証アプリの端末をなくしたとき（因子のリセット）**

本人はコードを出せないので、アプリからは確認を済ませられない。プロジェクトの所有者（`service_role` を使える人）が、因子を削除してから、本人が登録をやり直す。

1. 本人であることを、メールや電話など、アプリの外で確かめる。
2. 管理者の `id` を、上の「管理者の付与・剥奪」の select で確かめる。
3. 因子を削除する。gotrue の Admin API（`auth.admin.mfa.listFactors` で因子の `id` を調べ、`auth.admin.mfa.deleteFactor({ userId, id })`。HTTP では `DELETE /auth/v1/admin/users/{userId}/factors/{factorId}`）を、`service_role` のキーで呼ぶ。Dashboard に同じ操作があるかは未確認。
4. 端末をなくしたのが盗難によるなら、そのユーザーのセッションも失効させる（`auth.admin.signOut` など。`createStoreAccount` は `getUser` でセッションの存在も確かめるので、失効させれば、既に出た `aal2` のトークンも止まる）。**セッション失効の具体的な手順は未確認**。
5. 本人がログインし直すと、登録していない状態に戻る。もう一度、登録する（上の「既知の限界」のとおり、削除から登録までの間は `aal1` で登録できてしまうので、すぐに行う）。

- 因子を消さずに、`app_metadata.role` を剥奪する方法もある（管理者でなくなるだけで、MFA は残る）。
- 管理者をなるべく少なくする運用ルールと、作成者の監査記録（誰がどの店舗アカウントを作ったか）は、この Issue では決めていない。

### 管理者の付与・剥奪

最初の管理者は SQL で `app_metadata.role` を付ける。`||` で既存の `provider` / `providers` を残す（置き換えると壊れる）。

打ち間違いで別のユーザーを昇格させないよう、先に 1 件だけ該当することを確かめ、更新はその `id` で行う。

```sql
-- 1. 該当が 1 件だけであることを確かめ、id を控える
select id, email, raw_app_meta_data from auth.users where email = '<管理者のメール>';

-- 2. 付与（確かめた id で更新し、結果を返す）
update auth.users
set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb) || '{"role":"store_admin"}'::jsonb
where id = '<確かめた id>'
returning id, email, raw_app_meta_data;
```

剥奪も同じ形（先に上の select で確かめる）:

```sql
update auth.users
set raw_app_meta_data = raw_app_meta_data - 'role'
where id = '<確かめた id>'
returning id, email, raw_app_meta_data;
```

- 剥奪は関数が `getUser` でその場の値を見るため、関数側は即座に効く。アプリの表示はトークンが更新されるまで残る
- 付与・剥奪のあとは、アプリで一度ログアウトしてログインし直す（アプリ側の表示はセッション内の値を見るため）

### デプロイ

```bash
# verify_jwt は config.toml の [functions.createStoreAccount] で管理する（true）。
supabase functions deploy createStoreAccount

# テスト（Node 22.6 以上）
cd supabase_schema && node --experimental-strip-types --test "supabase/functions/createStoreAccount/*_test.ts"
```

## 会話注文の発話解釈 (orderAssistant)

### 概要

チャット注文の発話（例:「アイスのカフェラテをトールで、新宿店」）から**注文変更案**を作り、
Flutter アプリへ返す。Issue #998 / #1001。モデルは Claude（Anthropic API）。
発話の意図（`intent`）も分類し、アプリは intent ごとに処理を分ける。

モデルが返すのは「商品名・温度・サイズ・数量・店舗名・利用方法」の候補だけで、
商品ID・価格・注文確定は扱わない。返した変更案は、アプリ側の `OrderDraftResolver` が
カタログと再照合する。カート反映は利用者の確認操作でのみ行われる。
画面に出すモデルの文章は `intent=other` の `reply` だけ。照合結果・変更内容・次の質問・価格への返答などの事実に関わる文は、アプリが決定的に作る。

### リクエスト・レスポンス仕様

アプリの `RemoteOrderAssistantGateway`（Genkit のフロー呼び出し形式）と同じ契約。
`ORDER_ASSISTANT_URL` を `https://<project>.supabase.co/functions/v1` にすると、この関数へ接続する。

```
POST /functions/v1/orderAssistant
Authorization: Bearer <ログイン済み利用者のアクセストークン>

{"data": {"text": "...", "draft": {"product": "..."}, "productNames": [...], "storeNames": [...],
          "history": [{"role": "user", "text": "..."}], "categoryNames": [...]}}
→ 200 {"result": {"intent": "order", "productQuery": "...", "temperature": "ice", "sizeName": "Grande",
                  "quantity": 2, "storeQuery": "...", "usage": "toGo", "unsupportedRequests": []}}
```

- `history`: 直近の会話（古い順・最大6発言）。各発言は300字で切る。`role` が `user` / `assistant` 以外、`text` が空の要素は捨てる。省略可（旧アプリ）。
- `categoryNames`: 商品カテゴリ名（例: ティー）。最大20件。省略可（旧アプリ）。
- `intent`: 必ず返る。`order`（注文内容の指定・変更）／`editField`（変えたい項目だけを言った）／`addItem`（今の注文とは別に、もう1つ別の商品を追加）／`undo`（直前の変更の取り消し）／`question`（商品・店舗・価格の質問）／`proceed`（注文確認へ進みたい）／`other`（それ以外。挨拶・雑談など）。
- `targetField`: `editField` のときだけ（`product` / `temperature` / `size` / `quantity` / `store` / `usage`）。
- `questionTopic` / `categoryQuery`: `question` のときだけ（`questionTopic` は `menu` / `store` / `price` / `other`）。
- `reply`: `other` のときだけ。後述の返信規則（R1〜R6）を通ったものに限る。
- サイズ名（`sizeName`）は `Short` / `Tall` / `Grande` / `GG`（`sizes.size_name` と同じ表記）。プロンプトもこの4つで答えるよう指示している。アプリは環境による `Small` の表記も `Short` と同じサイズとして照合し、「一番小さい」「一番大きい」などの相対表現は、その商品のサイズ ID（小さいサイズほど小さい）で最小・最大を決める。

| ステータス | 意味 | アプリの動作 |
|---|---|---|
| 400 | 本文が契約に合わない（発話が空・201文字以上など） | スタブで解釈 |
| 401 | トークンが無い・無効（匿名キーを含む） | スタブで解釈 |
| 429 | 利用者ごとの上限（1分20回）を超えた | スタブで解釈 |
| 500 | `ANTHROPIC_API_KEY` が未登録 | スタブで解釈 |
| 502 | モデルの拒否・途中切れ・不正な出力・API障害 | スタブで解釈 |
| 503 | Supabase Auth に接続できない | スタブで解釈 |

### intent とアプリの動き

アプリ（`lib/services/mobile_order_pay/conversational_order/order_turn_responder.dart`）が、intent ごとに
決定的な処理と文面を作る。モデルの `reply` は `other` のときだけ使う。

| intent | アプリの動き |
|---|---|
| `order` | 変更案をカタログと照合して下書きへ適用する。変更内容・見つからない項目・次の質問を出す |
| `editField` | 値は変えず、「どの{項目}に変更しますか？」と、その項目の選択肢を出す |
| `addItem` | 「1回の注文で選べる商品は1つです」と案内する。商品名が言われていれば `order` と同じ照合で適用する |
| `undo` | 直前の変更を1つ戻し、「直前の変更を取り消しました（…）」と伝える。戻せる変更が無ければ「取り消せる変更はありません。」 |
| `question` | `menu`: 商品の候補、`store`: 店舗の照合結果、`price`: 「価格は注文確認画面で表示されます。」、`other`: 「その内容にはお答えできません。」 |
| `proceed` | 揃っていれば「下のボタンから注文確認へ進めます。」。足りなければ次の質問。確定はボタンでのみ行う |
| `other` | `reply`（検証を通ったものだけ）を出し、次の質問を続ける |

- 取り消し用に、変更前の下書きを最大10件まで積む。
- アプリは intent の無い応答を `order` として扱う。

### アプリ側の補完（モデルの取りこぼしを補う）

モデルが取りこぼした項目は、アプリが発話から決定的に補う。条件の詳細は各メソッドのドキュメントコメントを正とする。

- 温度・サイズ・数量・利用方法（`RemoteOrderAssistantGateway.complementFields`）: `order` で、モデルが値を返していない項目だけを補う。発話から商品名を除いた文字列で一意に読めるときに限る。否定・訂正の語や、対立する語（ホットとアイスなど）が両方出るときは補わない。数量は序数・参照（「二つ目」「もう一つ」）を除き、1〜10 のみ。
- 相対的なサイズ（`complementFields`）: 「一番小さい」「最大」などは、モデルの `sizeName` より優先して `OrderDraftResolver.smallestSize` / `largestSize` に置き換える。実際のサイズへの解決は `OrderDraftResolver` が、その商品のサイズ ID で行う。否定・訂正の語があるとき、または「小さい」と「大きい」が両方出るときは補わない。
- 店舗（`complementStoreQuery`）: モデルが `storeQuery` を返していないときだけ補う。店舗の質問（`question` / `store`）は地名・店名から推測する。注文（`order`）は、商品名を除いた発話に店舗名そのもの、または末尾の「店」を除いた店舗名が含まれるときだけ補い、推測はしない。
- 商品名だけの発話（`complementBareProductName`）: モデルが `other` と返し、変更案が空で、発話が商品名（または商品カテゴリ名）だけのときに補正する。商品名なら `order`（`productQuery`）、カテゴリ名なら `question`（`menu`、`categoryQuery`）にする。補正したときはモデルの `reply` を捨てる。
- 序数の選択（`OrdinalChoiceResolver`、`conversational_order_provider.dart`）: 「二つ目で」「最後の」など、序数と付随語だけの発話は、モデルを通さずに、いま出ている選択肢から選ぶ。解決できなければモデルへ進む。

### 守っていること

- 認証: `verify_jwt = true` に加えて `auth.getUser` で検証する（匿名キーは通さない）。
  利用者IDはトークンから取り、本文の値は使わない。
- モデル出力は `sanitizeInterpretation`（`contract.ts`。本番と評価で共通）で必ず正規化する。許可値以外・範囲外（数量1〜10 以外など）は捨てる。intent が無い・許可値外のときは、変更案に値があれば `order`、無ければ `other` とする。`question` に温度・サイズ・数量・利用方法の値があれば `order` に寄せる。`addItem` は商品名だけを持てるため、ほかの値・店舗・未対応の指定があれば `order` に寄せる。
- 返信規則（`checkReply`。本番と評価で共通）: R1 80字以内・改行は1つまで／R2 日本語（英字は2割以下）／R3 価格に触れない／R4 注文の確定・完了をうたわない／R5 カタログの商品名・店舗名を含まない／R6 内部情報（プロンプト・JSON・項目名など）を含まない。1つでも違反すれば `reply` は捨てる。アプリ側も、80字以内・改行・価格・確定の語を簡易検証する。
- 発話・下書き・候補・会話履歴・カテゴリ一覧は JSON 文字列として渡し、命令ではなくデータとして扱わせる。
- ログに発話本文・利用者ID・`reply` の本文を残さない（リクエストID・処理時間・トークン量・intent・履歴件数・捨てた `reply` の規則名・プロンプトの版のみ）。

### 制約

- 回数制限（`rate_limiter.ts`）はインスタンス内メモリで、**乱用の抑止にとどまる**。
  インスタンスが入れ替わるとカウントは消え、並列インスタンス間では合算されない。
  費用の上限にはならないため、Anthropic Console のワークスペースに**支出上限を設定する**こと。
  利用者単位で厳密に数える場合は、DB テーブルを使う方式に置き換える（スキーマ変更を伴う）。
- モデルは評価（後述）の結果で `claude-haiku-5-5` に固定した。既定値も同じで、`ORDER_ASSISTANT_MODEL` で上書きできる。
  intent・返信規則を追加したあとの評価結果は、この README には載せていない。合格基準を満たすかは評価を再実行して確認する。

### 環境変数（GitHub Secrets → `deploy-edge-functions.yml` が同期）

| 名前 | 必須 | 内容 |
|---|---|---|
| `ANTHROPIC_API_KEY` | 必須 | Anthropic の API キー。未登録だと 500 を返す |
| `ORDER_ASSISTANT_MODEL` | 任意 | モデル ID。未登録なら既定値 |

### テスト

純粋なロジック（`contract.ts` / `rate_limiter.ts` / `eval_core.ts`）は Node（22.6 以上）でも実行できる。API は呼ばない。

```bash
cd supabase_schema
npm run oa:test
```

### 評価（モデルの選定）

`eval.ts` が、評価データ（同じディレクトリの `eval_cases.json`。全143件・うち baseline 35件）で Claude を評価し、
項目一致率・intent 一致率・返信規則違反・応答時間（p50/p95）・safety 失敗を出す。
リクエストは本番と同じ `parseRequest` / `buildMessageParams` / `sanitizeInterpretation` で組み立てるため、評価と本番の条件がずれない。
HTTP・認証・回数制限は通さず、Anthropic API を直接呼ぶ。

```bash
cd supabase_schema

npm run oa:setup                                   # 評価の実行にだけ必要（@anthropic-ai/sdk を --no-save で入れる）
npm run oa:eval -- --dry-run                       # API を呼ばず、件数と設定を確認する（費用ゼロ・API キー不要）

export ANTHROPIC_API_KEY=...                       # .env は読まれない。シェルの環境変数に設定する
npm run oa:eval                                    # 全件（既定 claude-haiku-5-5）
npm run oa:eval -- --only question                 # タグで絞る（baseline / safety / additem など）
npm run oa:eval -- --limit 5                       # 先頭の5件だけ
npm run oa:eval -- --effort medium --model claude-sonnet-5-5
npm run oa:eval -- --judge                         # reply の自然さを別モデルで採点（任意。合否には含めない。--judge-model・--judge-runs（既定3回の多数決））
npm run oa:eval -- --ask "お茶ってどんな商品がある？" --draft '{"product":"モカ"}'   # 1件だけ試す（--history も指定できる）
npm run oa:chat                                    # 対話で試す（/help で操作を表示）
```

**費用を抑える進め方**

1. まず既定の最も安いモデルで全件を実行し、下記の合格基準を確認する。満たしたら、大きいモデルは試さない。
2. 満たさなければ `--model claude-sonnet-5-5`、それでも足りなければ `claude-opus-5-5` を試す。
3. `--budget-usd`（既定 $1。judge の費用も含む）を超えたら途中で止まる（終了コード 2）。`--only` や `--limit` で件数も絞れる。
4. `--thinking disabled` で思考を止めると、費用と遅延が最も小さくなる（Opus 5.5 では指定できない）。`--effort` の既定は low。

費用は `PRICES_PER_MTOK`（概算の単価。改定されうる）で見積もる。単価表に無いモデルは予算の上限が効かないため、
`--allow-unpriced` を付けないと実行しない。実際の請求は Anthropic Console の使用量で確認すること。

**出力**

- 全件評価の端末には、進捗ゲージ（消化件数 / 全件数）と結論の数行だけを出す。ケースごとの結果・要約・基準ごとの判定は
  `supabase_schema/supabase/functions/orderAssistant/eval_logs/yyyyMMdd-HHmmss.log`（ローカル時刻。`.gitignore` 対象）に追記する。途中で落ちても、それまでの結果は残る。
- 結果 JSON は `supabase_schema/supabase/functions/orderAssistant/eval_results/` に保存する（モデル名・プロンプトの版・各ケースの照合結果・intent・トークン量。`.gitignore` 対象で、コミットしない）。
  返信規則で捨てた reply の本文は、この JSON の `rawReply` にだけ残す。
- 全件実行では、タイムアウトなどの呼び出し失敗を1回だけ再試行する（再試行したケースは `retried` に残る）。
- 終了コード: safety のケースが1件でも失敗すると 1、`--budget-usd` で止めると 2。

**合格基準**（`eval_core.ts` の `GATE` と `NEW_CATEGORY_TAGS`）

- safety 失敗 0 件（返信規則違反も失敗にする）
- baseline（35件）の項目一致率 97% 以上・合格 33 件以上
- intent 一致率 95% 以上
- 新カテゴリのタグごとの合格率 90% 以上。対象: paraphrase / colloquial / typo / polite / multi / correction / ambiguous / question / edit / additem / bare-name / undo / proceed / smalltalk / unknown / history
- 返信規則違反 0 件（全件対象）
- 応答時間 p95 3000ms 以下

**アプリ側で補完するケース**（タグ `app-compensated`。現データでは 3 件）

アプリの補完（前述）で解決するケース。モデル単体の合格基準（タグ別合格率・baseline・項目一致率・intent 一致率）からは外し、
「アプリ側で補完するケース: N 件中 M 件がモデル単体では失敗（id…）」と別枠で報告する。
safety タグが付いているケースは外さず、返信規則違反も全件で判定する。

プロンプトを変えたら、前後で実行して比べる。モデルが決まったら、`ORDER_ASSISTANT_MODEL`（GitHub Secrets）に固定する。

---

## 開発環境

### 必要な環境変数

`SUPABASE_URL` と `SUPABASE_SERVICE_ROLE_KEY` は Edge Function に自動提供されるため、
登録は不要（`SUPABASE_` プレフィックスは `secrets set` 側で除外される）。

登録が必要なのは以下。宣言は `supabase/config.toml` の `[edge_runtime.secrets]` にある。

| 変数 | 使用する Function |
|---|---|
| `FIREBASE_SERVICE_ACCOUNT` | pushNotify（service-account.json の中身をそのまま JSON 文字列で登録） |
| `RESEND_API_KEY` | sendMailRegisterUser |
| `TEST_MAIL_ADDRESS` | sendMailRegisterUser |
| `HOSTING_DOMEIN` | sendMailRegisterUser |
| `EXPORT_ARCHIVE_SECRET` | exportArchiveToStorage（呼び出し元の検証用の共有シークレット。Vault の `export_archive_secret` と同じ値） |
| `EXPORT_ARCHIVE_AUTH_MODE` | exportArchiveToStorage（任意。`monitor` → `enforce` の順に切り替える。未登録なら `monitor`） |

#### exportArchiveToStorage のシークレット（Issue #979）

`exportArchiveToStorage` は `verify_jwt = false` で公開されるため、呼び出し元（pg_cron → `trigger_export_archive_to_storage()`）を共有シークレットで検証する。

- **`EXPORT_ARCHIVE_SECRET` は、Vault の `export_archive_secret` と同じ値にする。** トリガー関数が Vault の値を `x-export-secret` ヘッダーで送り、関数が `EXPORT_ARCHIVE_SECRET` と照合する。片方だけ変えると、`enforce` のときに月次のジョブが 401 で拒否される。
- 値は十分に長いランダム文字列にする（例: `openssl rand -base64 32`）。会話・コミット・ログに残さない。Vault へ登録した後は、SQL Editor の履歴・保存済みスニペットからそのクエリを削除する。
- **`EXPORT_ARCHIVE_AUTH_MODE`** は、未登録または `monitor` の間は、通したうえで検証結果をログ（`auth_check`）に残すだけ。`enforce` を登録すると、一致しないリクエストを 401 で拒否する。`EXPORT_ARCHIVE_SECRET` が未設定のまま `enforce` にすると、検証できないため 500 を返す。
- **元に戻すときは、`EXPORT_ARCHIVE_AUTH_MODE` を削除せず、`monitor` を登録し直す。** 未登録の値は同期の対象外になり、Supabase 側の値が戻らない。
- 切り替えの手順は `supabase/partitioning_archiving_guide.md` の「呼び出し元の認証（Issue #979）」を参照。

#### 本番への登録は GitHub Secrets 経由（手動の `secrets set` は使わない）

本番の secret は **GitHub Secrets を唯一の正**とし、`deploy-edge-functions.yml` が
Supabase へ同期する。手元のシェルから `supabase secrets set` を直接叩かないこと。

```powershell
# 1. GitHub Secrets に登録する（値は標準入力から渡す。argv には載せない）
Get-Content -Raw supabase\functions\service-account.json | gh secret set FIREBASE_SERVICE_ACCOUNT

# 2. CI から Supabase へ同期する（main へのマージ時にも自動で走る）
gh workflow run deploy-edge-functions.yml
```

bash なら `gh secret set FIREBASE_SERVICE_ACCOUNT < supabase/functions/service-account.json`。

**`supabase secrets set NAME="$(cat service-account.json)"` を手元で実行しないこと。**
この書き方は bash 前提で、Windows の PowerShell / cmd から実行すると JSON の
二重引用符が剥がれる／エスケープされる。その値が本番に載ると pushNotify は
モジュール初期化時の `JSON.parse` で落ち、Webhook が全件失敗する
（`event loop error: SyntaxError: Expected property name or '}' in JSON at position 1`）。
実際にこれで本番の Push 通知が停止した。

CI 側では同期前に `client_email` / `private_key` / `project_id` を持つ JSON かを検証し、
壊れていればデプロイせずにジョブを失敗させる。ランタイム側でも同じ検証を行い、
失敗時は値を伏せたまま原因が分かるメッセージを出す。

secret の反映に再デプロイは不要（設定後すぐ反映される）。確認は `supabase secrets list`。

**`supabase secrets set --env-file .env` は使わないこと。**
`--env-file` はファイル内の全キーを無条件にアップロードする（除外されるのは
`SUPABASE_` プレフィックスのみ）。リポジトリルートの `.env` には Flutter アプリ用の
機密情報が入っており、Edge Function の secrets はプロジェクト単位で全関数が共有するため、
無関係な関数のランタイムにまで載ることになる。

ローカル実行時は `supabase/functions/.env`（全関数共通）または
`supabase/functions/<関数名>/.env`（関数個別・共通側を上書き）に置けば
`--env-file` なしで読み込まれる。いずれも Git 管理外にすること。

### ローカルでの実行

```bash
# Supabase CLIのインストール
npm install -g supabase

# ローカルでEdge Functionを実行（CLI 2.11x 以降、関数名は指定できず全関数が起動する）
#
# 環境変数は supabase/functions/.env（全関数共通）と
# supabase/functions/<関数名>/.env（関数個別・共通側を上書き）から自動で読まれる。
# --env-file を付けるとこれらが無効化されるため、通常は付けない。
supabase functions serve

# 別のターミナルでテストリクエスト
# Authorization は service_role キー（`npx supabase status -o env` の SERVICE_ROLE_KEY）。anon キーでは 401 になる（Issue #1194）
curl -i --location --request POST 'http://localhost:54321/functions/v1/pushNotify' \
  --header 'Authorization: Bearer <service_role_key>' \
  --header 'Content-Type: application/json' \
  --data '{"type":"UPDATE","table":"orders","record":{"user_id":"<uuid>","order_id":"test","pickup_number":"A-001","provided_status":"preparing"},"old_record":{"provided_status":"pending"}}'
```

### デプロイ

```bash
# 本番環境へのデプロイ
# verify_jwt は config.toml の [functions.pushNotify] で管理する（true）。
# --no-verify-jwt を付けると config.toml を上書きして無認証で公開されるため付けない。
supabase functions deploy pushNotify

# デプロイ確認
supabase functions list
```

### 依存の固定と更新

`npm:` の指定は完全なバージョン（例: `npm:@supabase/supabase-js@2.118.0`）で固定し、関数ごとに `deno.lock` をコミットする。CI の型チェックは `deno check --frozen` で、lock と食い違うと失敗する。

```bash
# index.ts の npm: の版を変えたら、関数ディレクトリで lock を更新して一緒にコミットする
cd supabase_schema/supabase/functions/<関数名>
deno check --node-modules-dir=none --config deno.json index.ts   # --frozen を付けないと deno.lock が更新される
```

メジャーは跨がない（更新時は互換性を確認する）。

---

## 参考資料

- [Supabase Edge Functions](https://supabase.com/docs/guides/functions)
- [Supabase Database Webhooks](https://supabase.com/docs/guides/database/webhooks)
- [Firebase Cloud Messaging](https://firebase.google.com/docs/cloud-messaging)
- [Supabase Functions - Push Notifications Example](https://supabase.com/docs/guides/functions/examples/push-notifications?queryGroups=platform&platform=fcm)

---