-- Issue #1281: campaign_settings の書き込み権限を、anon・authenticated から取り消す（#1277・#1282 の続き）
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #   (1) 権限（テーブル単位）。適用前は anon・authenticated の 7 権限がすべて true、
-- #       適用後は anon・authenticated とも SELECT だけが true。service_role は変わらない。
-- #     select r.rolname as role, p.priv,
-- #            has_table_privilege(r.rolname, 'public.campaign_settings', p.priv) as granted
-- #       from (select rolname from pg_roles where rolname in ('anon', 'authenticated', 'service_role')) r
-- #      cross join (values ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE'),
-- #                         ('TRUNCATE'), ('TRIGGER'), ('REFERENCES')) p(priv)
-- #      order by 1, 2;
-- #   (2) ポリシー。適用の前後とも authenticated_users_can_read_campaigns（SELECT・roles は {authenticated}・qual は true）だけ。
-- #     select policyname, cmd, roles, qual, with_check
-- #       from pg_policies
-- #      where schemaname = 'public' and tablename = 'campaign_settings'
-- #      order by policyname;
-- #   (3) 件数（参考。このマイグレーションはデータを変えない。適用の前後で同じ値になる）。
-- #     select count(*) from public.campaign_settings;
-- #   (2) の結果が上の 1 行と違う（Dashboard で足した、リポジトリに無いポリシーがある）ときは、
-- #   末尾の DO ブロックが例外で適用を止める（db push のトランザクションごと戻る。権限が中途半端になることは無い）。
-- #   止まったら、ポリシーの扱いを先に決めてから、適用し直す。
-- ###########################################################################
--
-- 変更前の問題:
--   campaign_settings には、作成時（20250906103245）から、anon・authenticated へのテーブルの全権限
--   （SELECT・INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES）が付いたままになっている。
--   ポリシーは authenticated_users_can_read_campaigns（FOR SELECT・TO authenticated・USING (true)）の 1 つだけで、
--   書き込みを防いでいるのは RLS だけ（書き込みのポリシーが無いので、今は拒否される）。
--   RLS が無効になる、または書き込みのポリシーが足される、といった変更が起きた時点で、
--   利用者がキャンペーンの期間・有効フラグを書き換えられる状態になる。TRUNCATE は RLS の対象外。
--
-- このマイグレーション:
--   1. INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES を PUBLIC・anon・authenticated から外す。
--      SELECT と、service_role・所有者の権限は変えない。
--   2. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--
-- アプリの正規経路への影響: なし（lib/・server/・Edge Function・pg_cron・RPC・seed を確認済み）。
--   - アプリの読み取りは lib/data/repository/campaign_repository.dart の
--     select('start_date, end_date, is_active') だけ。SELECT の権限とポリシーは変えない。
--   - Edge Function・pg_cron・RPC・lib/・server/ に、campaign_settings への書き込み（INSERT・UPDATE・DELETE）は無い。
--   - seed.sql の INSERT は所有者（postgres）の権限で動く。
--   - 将来、キャンペーンを書き換える機能が要るときは、service_role か RPC（SECURITY DEFINER）を通す。
-- 既存行への影響: なし（権限の変更のみ。データは変えない。トリガー・制約も変えない）。
--
-- 対象外（別に扱う）:
--   - anon の SELECT 権限は残す。未ログインのホームでも、アプリが anon として読む（ポリシーが TO authenticated なので 0 行が返る）。
--     外すと 42501 になり、未ログインのホームを開くたびに Crashlytics に送られる。外すにはアプリ側の変更が要る。
--   - stores・star_rewards_exchange_items は別 Issue で扱う。
--   - SELECT のポリシーは変えない（作り直さない）。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（そのままコピーして使える）。
--   **戻すと、書き込みを防ぐのが RLS だけの状態に戻る。戻す前に、理由を Issue に残す。**
--   （戻した後は、このファイル末尾の検証ブロックを再実行しない。例外になる。）
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.campaign_settings TO anon, authenticated;
-- 再実行: REVOKE は冪等。2 回適用しても成功する。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. 権限（SELECT は残す。service_role と所有者の権限も残る）
-- ---------------------------------------------------------------------------
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
  ON TABLE public.campaign_settings
  FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. 検証（違えば例外にして、適用を止める）
-- ---------------------------------------------------------------------------
DO $do$
DECLARE
  v_role  text;
  v_priv  text;
  v_col   text;
BEGIN
  FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    -- 書き込み系の権限（テーブル単位）が無い
    FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES'] LOOP
      IF has_table_privilege(v_role, 'public.campaign_settings', v_priv) THEN
        RAISE EXCEPTION 'campaign_settings: % にテーブルの % 権限が残っています', v_role, v_priv;
      END IF;
    END LOOP;

    -- 列単位（has_column_privilege はテーブル単位の権限も含めて判定する）
    FOR v_col IN
      SELECT a.attname FROM pg_attribute a
       WHERE a.attrelid = 'public.campaign_settings'::regclass AND a.attnum > 0 AND NOT a.attisdropped
    LOOP
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'REFERENCES'] LOOP
        IF has_column_privilege(v_role, 'public.campaign_settings', v_col, v_priv) THEN
          RAISE EXCEPTION 'campaign_settings: % に列 % の % 権限が残っています', v_role, v_col, v_priv;
        END IF;
      END LOOP;
    END LOOP;

    -- SELECT は残っている（anon は、未ログインのホームがアプリから読むため残す）
    IF NOT has_table_privilege(v_role, 'public.campaign_settings', 'SELECT') THEN
      RAISE EXCEPTION 'campaign_settings: % の SELECT 権限がありません', v_role;
    END IF;
  END LOOP;

  -- PUBLIC にどの権限も無い
  IF EXISTS (
    SELECT 1
      FROM pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) AS a
     WHERE c.oid = 'public.campaign_settings'::regclass AND a.grantee = 0
  ) THEN
    RAISE EXCEPTION 'campaign_settings: PUBLIC に権限が残っています';
  END IF;

  -- service_role の権限は残っている
  FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] LOOP
    IF NOT has_table_privilege('service_role', 'public.campaign_settings', v_priv) THEN
      RAISE EXCEPTION 'campaign_settings: service_role の % 権限がありません', v_priv;
    END IF;
  END LOOP;
  IF NOT has_sequence_privilege('service_role', 'public.campaign_settings_id_seq', 'USAGE') THEN
    RAISE EXCEPTION 'campaign_settings_id_seq: service_role の USAGE 権限がありません';
  END IF;

  -- RLS は有効。書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーは無く、
  -- SELECT のポリシーはちょうど 1 つで、名前・roles・条件が想定どおり
  IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.campaign_settings'::regclass) THEN
    RAISE EXCEPTION 'campaign_settings: RLS が無効です';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies p
     WHERE p.schemaname = 'public' AND p.tablename = 'campaign_settings'
       AND p.cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL')
  ) THEN
    RAISE EXCEPTION 'campaign_settings: 書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが残っています';
  END IF;
  IF (SELECT count(*) FROM pg_policies p
       WHERE p.schemaname = 'public' AND p.tablename = 'campaign_settings' AND p.cmd = 'SELECT') <> 1 THEN
    RAISE EXCEPTION 'campaign_settings: SELECT のポリシーがちょうど 1 つではありません';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies p
     WHERE p.schemaname = 'public' AND p.tablename = 'campaign_settings' AND p.cmd = 'SELECT'
       AND p.policyname = 'authenticated_users_can_read_campaigns'
       AND p.roles = ARRAY['authenticated']::name[]
       AND p.qual = 'true'
  ) THEN
    RAISE EXCEPTION 'campaign_settings: SELECT のポリシーが authenticated_users_can_read_campaigns（TO authenticated・USING (true)）ではありません';
  END IF;
END
$do$;
