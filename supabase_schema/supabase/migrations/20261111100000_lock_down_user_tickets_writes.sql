-- Issue #1282: user_tickets の書き込み権限とポリシーを閉じる（#1277 の続き）
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #   (1) 権限（テーブル単位）。適用前は anon・authenticated の書き込み系が true、適用後は SELECT 以外が false。
-- #     select r.rolname as role, p.priv,
-- #            has_table_privilege(r.rolname, 'public.user_tickets', p.priv) as granted
-- #       from (select rolname from pg_roles where rolname in ('anon', 'authenticated', 'service_role')) r
-- #      cross join (values ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE'),
-- #                         ('TRUNCATE'), ('TRIGGER'), ('REFERENCES')) p(priv)
-- #      order by 1, 2;
-- #   (2) ポリシー。適用後は select_own_etickets だけが残り、roles は {authenticated}。
-- #     select policyname, cmd, roles, qual, with_check
-- #       from pg_policies
-- #      where schemaname = 'public' and tablename = 'user_tickets'
-- #      order by policyname;
-- #   (3) 件数（本番は 0 件の想定。0 件でなければ、適用の前に中身を確認する）。
-- #     select count(*) from public.user_tickets;
-- #   (4) cleanup_expired_user_tickets（SECURITY DEFINER。引数に下限の検査が無い）を呼べるのが service_role だけであること。
-- #       anon_exec・auth_exec が false、svc_exec が true なら想定どおり（true なら、先に別 Issue で EXECUTE を外す）。
-- #     select has_function_privilege('anon', 'public.cleanup_expired_user_tickets(integer)', 'EXECUTE') as anon_exec,
-- #            has_function_privilege('authenticated', 'public.cleanup_expired_user_tickets(integer)', 'EXECUTE') as auth_exec,
-- #            has_function_privilege('service_role', 'public.cleanup_expired_user_tickets(integer)', 'EXECUTE') as svc_exec;
-- ###########################################################################
--
-- 変更前の問題:
--   user_tickets には、作成時（20260105040224）から次が残っている。
--   - anon・authenticated へのテーブルの権限: INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES
--   - 本人の行を書けるポリシー insert_own_eticket・update_own_eticket・delete_own_eticket
--     （TO public。20260310000003 で (select auth.uid()) = user_id に書き換え済み）
--   そのため、ログイン済みの利用者が REST（/rest/v1/user_tickets）で、自分宛てのチケットを任意に発行できる
--   （ticket_type・definition_id・expired_at を自由に指定でき、id を指定すれば、シーケンスの権限が無くても通る。#1283）。
--   自分の行の is_used・expired_at・definition_id を書き換える、行を削除することもできる。
--
-- このマイグレーション:
--   1. insert_own_eticket・update_own_eticket・delete_own_eticket を外す。
--   2. select_own_etickets を TO authenticated に作り直す（条件は同じ: (select auth.uid()) = user_id）。
--      未ログイン（anon）は、元から auth.uid() が NULL で 0 件だった。ロールの指定を明示するだけで、見える行は変わらない。
--   3. INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES を PUBLIC・anon・authenticated から外す。
--      SELECT と、service_role・所有者の権限は変えない。
--   4. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--
-- アプリの正規経路への影響: なし（lib/・server/・Edge Function・seed・RPC・トリガー・pg_cron を確認済み）。
--   - アプリ・Edge Function・seed に、user_tickets への書き込み（INSERT・UPDATE・DELETE）は無い。
--   - 読み取りは RPC get_user_available_tickets・get_user_used_tickets（SECURITY INVOKER）で、
--     SELECT の権限と select_own_etickets で動く。この 2 つは変わらない。
--   - cleanup_expired_user_tickets は SECURITY DEFINER で、EXECUTE は service_role だけ。所有者の権限で DELETE する。
--   - トリガー trigger_set_used_at・update_user_tickets_updated_at は、UPDATE をする側の権限で動き、このマイグレーションと無関係。
--   - 将来、チケットの発行・使用済みへの更新が要るときは、RPC（SECURITY DEFINER）か service_role を通す。
-- 既存行への影響: なし（権限とポリシーの変更のみ。データは変えない。本番は 0 件）。
--
-- 対象外（別に扱う）:
--   - チケットの発行・使用済みにする RPC は作らない（必要になった時点で別 Issue）。
--   - anon の SELECT 権限は変えない（ポリシーが authenticated のみなので、anon が読める行は無い）。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（そのままコピーして使える）。
--   **戻すと、利用者が id を指定した INSERT で、任意のチケットを自分に発行できる状態に戻る。戻す前に、理由を Issue に残す。**
--   （user_tickets_id_seq の権限は、#1283 で外したまま。戻し方では戻さない。戻した後は、このファイル末尾の検証ブロックを再実行しない。）
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
--     ON TABLE public.user_tickets
--     TO anon, authenticated;
--   DROP POLICY IF EXISTS "select_own_etickets" ON public.user_tickets;
--   CREATE POLICY "select_own_etickets" ON public.user_tickets
--     AS PERMISSIVE FOR SELECT TO public USING (((select auth.uid()) = user_id));
--   CREATE POLICY "insert_own_eticket" ON public.user_tickets
--     AS PERMISSIVE FOR INSERT TO public WITH CHECK (((select auth.uid()) = user_id));
--   CREATE POLICY "update_own_eticket" ON public.user_tickets
--     AS PERMISSIVE FOR UPDATE TO public
--     USING (((select auth.uid()) = user_id)) WITH CHECK (((select auth.uid()) = user_id));
--   CREATE POLICY "delete_own_eticket" ON public.user_tickets
--     AS PERMISSIVE FOR DELETE TO public USING (((select auth.uid()) = user_id));
-- 再実行: DROP POLICY IF EXISTS → CREATE POLICY と REVOKE は冪等。2 回適用しても成功する。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. 書き込み系のポリシーを外す
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "insert_own_eticket" ON public.user_tickets;
DROP POLICY IF EXISTS "update_own_eticket" ON public.user_tickets;
DROP POLICY IF EXISTS "delete_own_eticket" ON public.user_tickets;

-- ---------------------------------------------------------------------------
-- 2. SELECT のポリシー: 本人の行だけ、authenticated に限る
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "select_own_etickets" ON public.user_tickets;

CREATE POLICY "select_own_etickets"
  ON public.user_tickets
  AS PERMISSIVE
  FOR SELECT
  TO authenticated
  USING (((SELECT auth.uid()) = user_id));

-- ---------------------------------------------------------------------------
-- 3. 権限（SELECT は残す。service_role と所有者の権限も残る）
-- ---------------------------------------------------------------------------
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
  ON TABLE public.user_tickets
  FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. 検証（違えば例外にして、適用を止める）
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
      IF has_table_privilege(v_role, 'public.user_tickets', v_priv) THEN
        RAISE EXCEPTION 'user_tickets: % にテーブルの % 権限が残っています', v_role, v_priv;
      END IF;
    END LOOP;

    -- 列単位（has_column_privilege はテーブル単位の権限も含めて判定する）
    FOR v_col IN
      SELECT a.attname FROM pg_attribute a
       WHERE a.attrelid = 'public.user_tickets'::regclass AND a.attnum > 0 AND NOT a.attisdropped
    LOOP
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'REFERENCES'] LOOP
        IF has_column_privilege(v_role, 'public.user_tickets', v_col, v_priv) THEN
          RAISE EXCEPTION 'user_tickets: % に列 % の % 権限が残っています', v_role, v_col, v_priv;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;

  -- PUBLIC にどの権限も無い
  IF EXISTS (
    SELECT 1
      FROM pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) AS a
     WHERE c.oid = 'public.user_tickets'::regclass AND a.grantee = 0
  ) THEN
    RAISE EXCEPTION 'user_tickets: PUBLIC に権限が残っています';
  END IF;

  -- authenticated の SELECT は残っている
  IF NOT has_table_privilege('authenticated', 'public.user_tickets', 'SELECT') THEN
    RAISE EXCEPTION 'user_tickets: authenticated の SELECT 権限がありません';
  END IF;

  -- service_role の権限は残っている
  FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] LOOP
    IF NOT has_table_privilege('service_role', 'public.user_tickets', v_priv) THEN
      RAISE EXCEPTION 'user_tickets: service_role の % 権限がありません', v_priv;
    END IF;
  END LOOP;
  IF NOT has_sequence_privilege('service_role', 'public.user_tickets_id_seq', 'USAGE') THEN
    RAISE EXCEPTION 'user_tickets_id_seq: service_role の USAGE 権限がありません';
  END IF;

  -- RLS は有効。書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーは無く、SELECT のポリシーはちょうど 1 つで authenticated のみ
  IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.user_tickets'::regclass) THEN
    RAISE EXCEPTION 'user_tickets: RLS が無効です';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies p
     WHERE p.schemaname = 'public' AND p.tablename = 'user_tickets'
       AND p.cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL')
  ) THEN
    RAISE EXCEPTION 'user_tickets: 書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが残っています';
  END IF;
  IF (SELECT count(*) FROM pg_policies p
       WHERE p.schemaname = 'public' AND p.tablename = 'user_tickets' AND p.cmd = 'SELECT') <> 1 THEN
    RAISE EXCEPTION 'user_tickets: SELECT のポリシーがちょうど 1 つではありません';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies p
     WHERE p.schemaname = 'public' AND p.tablename = 'user_tickets' AND p.cmd = 'SELECT'
       AND p.roles = ARRAY['authenticated']::name[]
  ) THEN
    RAISE EXCEPTION 'user_tickets: SELECT のポリシーの roles が {authenticated} ではありません';
  END IF;
END
$do$;
