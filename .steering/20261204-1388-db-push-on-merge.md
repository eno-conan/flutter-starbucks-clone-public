# #1388 マイグレーションの main マージで、本番 DB へ自動適用する

## 目的

手作業の `db push` をなくし、適用漏れを防ぐ。

## 変更ファイル

- `.github/workflows/db-push.yml`（新規）
- `docs/content/release/cicd.md`
- `.claude/rules/supabase/migrations.md`

## 検証方法

- YAML の構文確認と、CLI 3.5.0 の `--help` でフラグを確認
- マージ後に、手動実行（dry-run）で本番への接続と一覧を確認（ユーザーの指示で行う）

## 完了条件

- #1388 の完了条件

## 判断

- PR では本番に接続しない（Supabase 公式の例に合わせる）
- ワークフロー自身は push の対象パスに入れない。入れると、追加の PR をマージした時点で未適用分が本番に入るため
- 手動実行は既定を dry-run にする。初回に、適用せずに一覧を確認するため
- `--skip-vault` を付ける。CI から Vault の値を書き換えないため
- `/dev-loop` は使わず直接実装する
