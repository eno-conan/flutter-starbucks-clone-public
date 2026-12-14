-- Issue #1292: star_rewards_exchange_items の書き込み権限を、anon・authenticated から取り消す（#1281・#1282 の続き）
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #   (1) 権限（テーブル単位）。適用前は anon・authenticated の 7 権限がすべて true、
-- #       適用後は anon・authenticated とも SELECT だけが true。service_role は変わらない。
-- #     select r.rolname as role, p.priv,
-- #            has_table_privilege(r.rolname, 'public.star_rewards_exchange_items', p.priv) as granted
-- #       from (select rolname from pg_roles where rolname in ('anon', 'authenticated', 'service_role')) r
-- #      cross join (values ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE'),
-- #                         ('TRUNCATE'), ('TRIGGER'), ('REFERENCES')) p(priv)
-- #      order by 1, 2;
-- #   (2) ポリシー。適用の前後とも star_rewards_exchange_items_select_policy（SELECT・roles は {public}・qual は true）だけ。
-- #     select policyname, cmd, roles, qual, with_check
-- #       from pg_policies
-- #      where schemaname = 'public' and tablename = 'star_rewards_exchange_items'
-- #      order by policyname;
-- #   (3) 件数（参考。このマイグレーションはデータを変えない。適用の前後で同じ値になる）。
-- #     select count(*) from public.star_rewards_exchange_items;
-- #   (2) の結果が上の 1 行と違う（Dashboard で足した、リポジトリに無いポリシーがある）ときは、
-- #   末尾の DO ブロックが例外で適用を止める（db push のトランザクションごと戻る。権限が中途半端になることは無い）。
-- #   止まったら、ポリシーの扱いを先に決めてから、適用し直す。
-- ###########################################################################
--
-- 変更前の問題:
--   star_rewards_exchange_items には、作成時（20250316053748）から、anon・authenticated へのテーブルの全権限
--   （SELECT・INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES）が付いたままになっている。
--   ポリシーは star_rewards_exchange_items_select_policy（FOR SELECT・TO public・USING (true)）の 1 つだけで、
--   書き込みを防いでいるのは RLS だけ（書き込みのポリシーが無いので、今は拒否される）。
--   RLS が無効になる、または書き込みのポリシーが足される、といった変更が起きた時点で、
--   利用者がスター交換商品の名前・画像・必要ポイント（points）を書き換えられる状態になる。TRUNCATE は RLS の対象外（ただし、star_usage の外部キーの参照先なので、CASCADE 無しの TRUNCATE は失敗し、star_usage の TRUNCATE 権限は #1249 で外れている。実害は、RLS が壊れたときの INSERT・UPDATE・DELETE のほうが大きい）。
--   points はスター交換の根拠になりうる値（ただし use_star_points は現状クライアント入力の p_point_used を使い、
--   この表の points を見ていない）。
--
-- このマイグレーション:
--   1. INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES を PUBLIC・anon・authenticated から外す。
--      SELECT と、service_role・所有者の権限は変えない。
--   2. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--
-- アプリの正規経路への影響: なし（lib/・server/・Edge Function・pg_cron・RPC・seed を確認済み）。
--   - この表に書く経路は、lib/・server/・Edge Function・pg_cron・RPC のどこにも無い。
--   - use_star_points・handle_star_acquisition（SECURITY DEFINER）は、この表を読みも書きもしない。
--   - 書くのは seed.sql（所有者 postgres の権限）と、所有者・service_role として動く既存の pgTAP だけ。
--   - get_user_available_tickets・get_user_used_tickets（SECURITY INVOKER）がこの表を JOIN して読むので、
--     authenticated の SELECT 権限は残す。
--   - 将来、交換商品を書き換える機能が要るときは、service_role か RPC（SECURITY DEFINER）を通す。
-- 既存行への影響: なし（権限の変更のみ。データは変えない。トリガー・制約も変えない）。
--
-- 対象外（別に扱う）:
--   - SELECT のポリシー・権限は変えない（作り直さない）。
--   - anon の SELECT 権限も残す。ポリシーが TO public の公開マスタで、商品マスタ（#1251）と同じ扱い。
--   - kv_store_aac956c6 は別のマイグレーション（20261113110000）で扱う。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（そのままコピーして使える）。
--   **戻すと、書き込みを防ぐのが RLS だけの状態に戻る。戻す前に、理由を Issue に残す。**
--   （戻した後は、このファイル末尾の検証ブロックを再実行しない。例外になる。）
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.star_rewards_exchange_items TO anon, authenticated;
-- 再実行: REVOKE は冪等。2 回適用しても成功する。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. 権限（SELECT は残す。service_role と所有者の権限も残る）
-- ---------------------------------------------------------------------------
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
  ON TABLE public.star_rewards_exchange_items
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
      IF has_table_privilege(v_role, 'public.star_rewards_exchange_items', v_priv) THEN
        RAISE EXCEPTION 'star_rewards_exchange_items: % にテーブルの % 権限が残っています', v_role, v_priv;
      END IF;
    END LOOP;

    -- 列単位（has_column_privilege はテーブル単位の権限も含めて判定する）
    FOR v_col IN
      SELECT a.attname FROM pg_attribute a
       WHERE a.attrelid = 'public.star_rewards_exchange_items'::regclass AND a.attnum > 0 AND NOT a.attisdropped
    LOOP
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'REFERENCES'] LOOP
        IF has_column_privilege(v_role, 'public.star_rewards_exchange_items', v_col, v_priv) THEN
          RAISE EXCEPTION 'star_rewards_exchange_items: % に列 % の % 権限が残っています', v_role, v_col, v_priv;
        END IF;
      END LOOP;
    END LOOP;

    -- SELECT は残っている（アプリの RPC が authenticated で読む。anon は公開マスタとして残す）
    IF NOT has_table_privilege(v_role, 'public.star_rewards_exchange_items', 'SELECT') THEN
      RAISE EXCEPTION 'star_rewards_exchange_items: % の SELECT 権限がありません', v_role;
    END IF;
  END LOOP;

  -- PUBLIC にどの権限も無い
  IF EXISTS (
    SELECT 1
      FROM pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) AS a
     WHERE c.oid = 'public.star_rewards_exchange_items'::regclass AND a.grantee = 0
  ) THEN
    RAISE EXCEPTION 'star_rewards_exchange_items: PUBLIC に権限が残っています';
  END IF;

  -- service_role の権限は残っている
  FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] LOOP
    IF NOT has_table_privilege('service_role', 'public.star_rewards_exchange_items', v_priv) THEN
      RAISE EXCEPTION 'star_rewards_exchange_items: service_role の % 権限がありません', v_priv;
    END IF;
  END LOOP;
  IF NOT has_sequence_privilege('service_role', 'public.star_rewards_exchange_items_id_seq', 'USAGE') THEN
    RAISE EXCEPTION 'star_rewards_exchange_items_id_seq: service_role の USAGE 権限がありません';
  END IF;

  -- RLS は有効。書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーは無く、
  -- SELECT のポリシーはちょうど 1 つで、名前・roles・条件が想定どおり
  IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.star_rewards_exchange_items'::regclass) THEN
    RAISE EXCEPTION 'star_rewards_exchange_items: RLS が無効です';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies p
     WHERE p.schemaname = 'public' AND p.tablename = 'star_rewards_exchange_items'
       AND p.cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL')
  ) THEN
    RAISE EXCEPTION 'star_rewards_exchange_items: 書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが残っています';
  END IF;
  IF (SELECT count(*) FROM pg_policies p
       WHERE p.schemaname = 'public' AND p.tablename = 'star_rewards_exchange_items' AND p.cmd = 'SELECT') <> 1 THEN
    RAISE EXCEPTION 'star_rewards_exchange_items: SELECT のポリシーがちょうど 1 つではありません';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies p
     WHERE p.schemaname = 'public' AND p.tablename = 'star_rewards_exchange_items' AND p.cmd = 'SELECT'
       AND p.policyname = 'star_rewards_exchange_items_select_policy'
       AND p.roles = ARRAY['public']::name[]
       AND p.qual = 'true'
  ) THEN
    RAISE EXCEPTION 'star_rewards_exchange_items: SELECT のポリシーが star_rewards_exchange_items_select_policy（TO public・USING (true)）ではありません';
  END IF;
END
$do$;
