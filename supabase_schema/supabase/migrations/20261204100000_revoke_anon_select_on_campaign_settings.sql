-- Issue #1293: campaign_settings の SELECT 権限を anon から取り消す（#1281 の続き）
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #     select r.rolname as role, has_table_privilege(r.rolname, 'public.campaign_settings', 'SELECT') as can_select
-- #       from pg_roles r
-- #      where r.rolname in ('anon', 'authenticated', 'service_role')
-- #      order by 1;
-- #   適用前は 3 ロールとも true。適用後は anon だけが false。
-- ###########################################################################
--
-- 変更前の問題:
--   anon に、使われない SELECT 権限が残っている。ポリシーが TO authenticated なので今は 0 行だが、
--   TO public のポリシーが紛れ込むと、未ログインの利用者にキャンペーンの全行が見える。
--
-- アプリの正規経路への影響: なし。
--   - アプリは、未ログインのとき campaign_settings を問い合わせない（PR #1300）。
--   - authenticated の SELECT 権限とポリシーは変えない。
--   - PR #1300 より前の版のアプリが未ログインで問い合わせると 42501 になる（画面の表示は変わらない）。
--     古い版を使う利用者がいないことは、確認済み（2026-12-04）。
-- 既存行への影響: なし（権限の変更のみ）。
--
-- 20261112100000_lock_down_campaign_settings_writes.sql の「anon の SELECT 権限は残す」という説明と、
-- 末尾の検証ブロックは、このマイグレーションより前の状態を表す（適用後に再実行すると例外になる）。
--
-- 戻し方: 新しいマイグレーションで、次を実行する。
--   GRANT SELECT ON TABLE public.campaign_settings TO anon;
-- 再実行: REVOKE は冪等。2 回適用しても成功する。
-- ============================================================================

REVOKE SELECT ON TABLE public.campaign_settings FROM PUBLIC, anon;

-- 検証（違えば例外にして、適用を止める）
DO $do$
BEGIN
  -- テーブル単位・列単位とも、anon は読めない
  IF has_any_column_privilege('anon', 'public.campaign_settings', 'SELECT') THEN
    RAISE EXCEPTION 'campaign_settings: anon に SELECT 権限が残っています';
  END IF;
  IF NOT has_table_privilege('authenticated', 'public.campaign_settings', 'SELECT') THEN
    RAISE EXCEPTION 'campaign_settings: authenticated の SELECT 権限がありません';
  END IF;
  IF NOT has_table_privilege('service_role', 'public.campaign_settings', 'SELECT') THEN
    RAISE EXCEPTION 'campaign_settings: service_role の SELECT 権限がありません';
  END IF;
END
$do$;
