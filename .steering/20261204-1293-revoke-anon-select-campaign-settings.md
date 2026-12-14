# #1293 DB 側: campaign_settings の anon の SELECT 権限を外す

## 目的

未ログインのアプリが問い合わせなくなった（PR #1300）ので、使われない anon の SELECT 権限を外す。

## 変更ファイル

- `supabase_schema/supabase/migrations/20261204100000_revoke_anon_select_on_campaign_settings.sql`（新規）
- `supabase_schema/supabase/tests/database/campaign_settings_write_lockdown.test.sql`
- `docs/content/design/0010-database.md`
- `supabase_schema/supabase/supabase_table_definitions.md`（「最終更新」）

## 検証方法

- `bash scripts/check-migration-versions.sh`
- CI の pgTAP と Schema Docs（手元は Docker が無く実行できない）
- 本番への適用と確認はユーザーが行う

## 完了条件

- anon に `campaign_settings` の権限が無く、読むと `42501` になる
- authenticated の SELECT と service_role の権限は変わらない

## 判断

- 「アプリの行き渡り」の条件は満たすとみなす。古い版を使う人がいないことをユーザーに確認した（2026-12-04）
- Issue にある `20261112100000_*` のコメント修正はしない。適用済みのマイグレーションは書き換えないルールのため、経緯は新しいマイグレーションに書く
- `/dev-loop` は使わず直接実装する
