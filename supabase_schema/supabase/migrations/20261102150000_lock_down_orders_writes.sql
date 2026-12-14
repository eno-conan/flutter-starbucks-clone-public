-- Issue #1214（段階 A）: orders / orders_detail の書き込みの経路を閉じる。注文の作成は RPC だけにする
--
-- ###########################################################################
-- # 適用の前提（必ず確認する）
-- #   (1) 旧アプリが POST /rest/v1/orders で直接 INSERT していないこと。
-- #       本番の API ログ（Dashboard の Logs -> API Edge Logs）で、/rest/v1/orders への POST が
-- #       無いことを確認する。直接 INSERT していた旧アプリは、このマイグレーションのあと
-- #       42501（permission denied for table orders）で注文を作れなくなる。
-- #       本番の API ログの保持期間は短い（数日〜）ので、ログに無くても、まれにしか起動しない旧版が
-- #       残っている可能性がある。
-- #   (2) db push は、未適用のマイグレーションを全部まとめて適用する。
-- #       20261102140000_revoke_update_on_orders_stage2.sql（#1201 の段階 2）は、
-- #       全店舗の端末が RPC 経由の新アプリになってから適用するもので、本番には未適用。
-- #       それが未適用のうちにこのマイグレーションを db push すると、段階 2 も一緒に適用される。
-- #       先に `npx supabase db push --linked --dry-run` で、適用の対象を確認する。
-- ###########################################################################
--
-- 変更前の問題:
--   orders の INSERT のポリシー insert_own_orders（20260310000003_fix_rls_auth_initplan.sql）は
--   TO public・WITH CHECK (auth.uid() = user_id) だけで、列の値を見ない。さらに、作成時
--   （20250315231121_create_orders_table.sql）に anon / authenticated へ DELETE・INSERT・REFERENCES・
--   SELECT・TRIGGER・TRUNCATE・UPDATE の権限が付いたままになっている。
--   そのため、ログイン済みの利用者が REST（/rest/v1/orders）で、store_number・金額・provided_status・
--   pickup_number を自由に指定した注文を直接作れる。
--   orders_detail（20250316004640_create_orders_detail_table.sql）も、同じ権限が付いたまま。
--   INSERT のポリシーが無いので、いまは RLS が拒否しているが、ポリシーを足すと書き込めてしまう。
--   アーカイブ 2 テーブル（orders_archive / orders_detail_archive）は、RLS が有効でポリシーが無いが、
--   Supabase の既定の権限（anon / authenticated への ALL）が付いている可能性がある。
--   create_order_with_details には REVOKE EXECUTE FROM PUBLIC, anon が無い（anon は auth.uid() が
--   NULL なので例外になるだけ）。
--   保守用の関数（cron から呼ぶ 6 つ）にも穴があった。archive_old_orders(integer) は SECURITY DEFINER で、
--   呼び出し元の確認も p_retention_months の下限の検査も無い。0 以下を渡すと、orders と紐づく
--   star_acquisitions・star_usage・orders_detail がすべてアーカイブ表へ移り、元の表から消える。
--   つまり orders を呼び出し元が消せる経路が、この関数にあった。EXECUTE の REVOKE が無く
--   （PostgreSQL の既定で PUBLIC、Supabase の既定で anon・authenticated にも付く）、
--   POST /rest/v1/rpc/archive_old_orders を anon のキーだけで呼べる見込み（本番の ACL は未確認）。
--   全マイグレーションを grep した REVOKE の状態（適用前）:
--     archive_old_orders(integer)                 未済み（20260319000002 の GRANT TO service_role だけ）
--     archive_old_star_usage(integer)             未済み（同上）
--     cleanup_expired_user_tickets(integer)       未済み（同上）
--     cleanup_abandoned_carts(integer)            未済み（同上）
--     cleanup_expired_pre_signup_users(integer)   REVOKE 済み（20260820100004）
--     cleanup_email_check_rate_limits(integer)    REVOKE 済み（20260820100004）
--   cron（supabase_schema/cron/archive_data.sql）は所有者（postgres）として呼ぶので、影響を受けない。
--   アプリ・Edge Function から、これらの関数は呼ばれていない。
--
-- このマイグレーション:
--   1. DROP POLICY insert_own_orders（orders に INSERT のポリシーが無くなる）。
--   2. orders: INSERT・DELETE・TRUNCATE・TRIGGER・REFERENCES を PUBLIC・anon・authenticated から外す。
--      SELECT は外さない（アプリが自分の注文・担当店舗の注文を読む）。
--      UPDATE は 20261102140000 で外すので、ここでは触れない。
--   3. orders_detail: INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES を同じく外す。SELECT は残す。
--   4. orders_archive / orders_detail_archive: すべての権限を PUBLIC・anon・authenticated から外す
--      （service_role の SELECT・INSERT は残る）。
--   5. create_order_with_details: EXECUTE を PUBLIC・anon から外し、authenticated・service_role に付ける。
--      （関数の本体は変えない。引数は 20260820100003_step3_user_deletion_policy.sql の定義と同じ 10 個。
--        これ以外のオーバーロードは無い。20260820100002 で古い版を DROP している）
--   6. 保守用の関数のうち REVOKE が未済みの 4 つ（archive_old_orders・archive_old_star_usage・
--      cleanup_expired_user_tickets・cleanup_abandoned_carts）の EXECUTE を PUBLIC・anon・authenticated から外す。
--      service_role の GRANT は維持する（REVOKE 済みの 2 つは、検証だけに含める）。
--   7. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--      保守用の関数 6 つの EXECUTE、create_order_with_details のオーバーロードが 1 つだけであること、
--      アーカイブ 2 テーブルの RLS 有効も確かめる。
--   テーブルへの REVOKE は、同じ種類の列単位の権限も各列から外す（PostgreSQL 16 で実測）。
--   防御トリガー trg_orders_guard_update、RLS の有効化、SELECT のポリシーは変えない。
--
-- アプリの正規経路への影響: なし（適用の前提を満たしている場合）。
--   注文の作成は RPC create_order_with_details（SECURITY DEFINER。所有者の権限で動く）だけで、
--   権限の撤去の影響を受けない。アプリの直接 INSERT（OrderRepository.createOrder）は使われていない。
--   ほかに orders / orders_detail に書く経路も影響を受けない。
--     - アーカイブ（archive_old_orders。SECURITY DEFINER。pg_cron と service_role から動く）:
--       orders・orders_detail の DELETE とアーカイブ 2 テーブルへの INSERT は、所有者の権限で動く。
--     - auth.users 削除による user_id の ON DELETE SET NULL: テーブルの所有者として動く。
--     - service_role: orders・orders_detail の権限は変えない。
--     - seed.sql: postgres で実行されるので影響しない。Edge Function に orders への書き込みは無い。
-- 既存行への影響: なし（ポリシーと権限の変更のみ。データは変えない）。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（そのままコピーして使える）。
--   **この戻し方は、脆弱な状態（直接 INSERT・DELETE・TRUNCATE ができ、保守用の関数を anon が呼べる状態）へ戻る。
--   戻す前に、理由を Issue に残す。**
--   DROP POLICY IF EXISTS "insert_own_orders" ON public.orders;
--   CREATE POLICY "insert_own_orders"
--     ON public.orders
--     AS permissive
--     FOR INSERT
--     TO public
--     WITH CHECK (((select auth.uid()) = user_id));
--   GRANT INSERT, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.orders TO anon, authenticated;
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.orders_detail TO anon, authenticated;
--   GRANT EXECUTE ON FUNCTION public.create_order_with_details(
--     character varying, character varying, smallint, smallint, character varying,
--     integer, integer, character varying, jsonb, smallint) TO PUBLIC, anon;
--   保守用の関数の EXECUTE を戻す場合は、必要な関数・必要な権限だけを戻す（通常は戻す必要が無い）:
--   GRANT EXECUTE ON FUNCTION public.archive_old_orders(integer) TO anon, authenticated;  -- 必要な関数・ロールだけ
--   アーカイブ 2 テーブルの権限は、戻す必要が無い（アプリは使わない。戻すと誰でも読める・書ける状態に戻る）。
--   戻す前に、なぜ必要かを Issue に残す。
-- 再実行: DROP POLICY IF EXISTS・REVOKE・GRANT は冪等。COMMENT ON TABLE は変えない（定義書の自動生成に影響するため）。

-- ---------------------------------------------------------------------------
-- 1. INSERT のポリシーを外す
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "insert_own_orders" ON public.orders;

-- ---------------------------------------------------------------------------
-- 2. 不要な権限を外す（SELECT は残す。service_role と所有者の権限も残る）
-- ---------------------------------------------------------------------------
REVOKE INSERT, DELETE, TRUNCATE, TRIGGER, REFERENCES
  ON TABLE public.orders
  FROM PUBLIC, anon, authenticated;

REVOKE INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
  ON TABLE public.orders_detail
  FROM PUBLIC, anon, authenticated;

REVOKE ALL
  ON TABLE public.orders_archive, public.orders_detail_archive
  FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. create_order_with_details の EXECUTE（未ログインで呼べないようにする）
-- ---------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.create_order_with_details(
  character varying, character varying, smallint, smallint, character varying,
  integer, integer, character varying, jsonb, smallint
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.create_order_with_details(
  character varying, character varying, smallint, smallint, character varying,
  integer, integer, character varying, jsonb, smallint
) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. 保守用の関数（cron から呼ぶもの）の EXECUTE。service_role の GRANT は維持する
--    cleanup_expired_pre_signup_users・cleanup_email_check_rate_limits は 20260820100004 で REVOKE 済み
-- ---------------------------------------------------------------------------
REVOKE EXECUTE ON FUNCTION public.archive_old_orders(integer)            FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.archive_old_star_usage(integer)        FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.cleanup_expired_user_tickets(integer)  FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.cleanup_abandoned_carts(integer)       FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5. 検証
-- ---------------------------------------------------------------------------
DO $do$
DECLARE
  v_role  text;
  v_maint text;
  v_tbl   text;
  v_priv  text;
  v_col   text;
  v_fn    constant text := 'public.create_order_with_details(character varying, character varying, smallint, smallint, character varying, integer, integer, character varying, jsonb, smallint)';
BEGIN
  FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP

    -- orders: テーブル単位（UPDATE は 20261102140000 で外すので見ない）
    FOREACH v_priv IN ARRAY ARRAY['INSERT', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES'] LOOP
      IF has_table_privilege(v_role, 'public.orders', v_priv) THEN
        RAISE EXCEPTION 'orders: % にテーブルの % 権限が残っています', v_role, v_priv;
      END IF;
    END LOOP;

    -- orders: 列単位（has_column_privilege はテーブル単位の権限も含めて判定する）
    FOR v_col IN
      SELECT a.attname FROM pg_attribute a
       WHERE a.attrelid = 'public.orders'::regclass AND a.attnum > 0 AND NOT a.attisdropped
    LOOP
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'REFERENCES'] LOOP
        IF has_column_privilege(v_role, 'public.orders', v_col, v_priv) THEN
          RAISE EXCEPTION 'orders: % に列 % の % 権限が残っています', v_role, v_col, v_priv;
        END IF;
      END LOOP;
    END LOOP;

    -- orders_detail: テーブル単位
    FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES'] LOOP
      IF has_table_privilege(v_role, 'public.orders_detail', v_priv) THEN
        RAISE EXCEPTION 'orders_detail: % にテーブルの % 権限が残っています', v_role, v_priv;
      END IF;
    END LOOP;

    -- orders_detail: 列単位
    FOR v_col IN
      SELECT a.attname FROM pg_attribute a
       WHERE a.attrelid = 'public.orders_detail'::regclass AND a.attnum > 0 AND NOT a.attisdropped
    LOOP
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'REFERENCES'] LOOP
        IF has_column_privilege(v_role, 'public.orders_detail', v_col, v_priv) THEN
          RAISE EXCEPTION 'orders_detail: % に列 % の % 権限が残っています', v_role, v_col, v_priv;
        END IF;
      END LOOP;
    END LOOP;

    -- アーカイブ 2 テーブル: どの権限も無い
    FOREACH v_tbl IN ARRAY ARRAY['orders_archive', 'orders_detail_archive'] LOOP
      FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES'] LOOP
        IF has_table_privilege(v_role, format('public.%I', v_tbl), v_priv) THEN
          RAISE EXCEPTION '%: % にテーブルの % 権限が残っています', v_tbl, v_role, v_priv;
        END IF;
      END LOOP;
      FOR v_col IN
        SELECT a.attname FROM pg_attribute a
         WHERE a.attrelid = format('public.%I', v_tbl)::regclass AND a.attnum > 0 AND NOT a.attisdropped
      LOOP
        FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'REFERENCES'] LOOP
          IF has_column_privilege(v_role, format('public.%I', v_tbl), v_col, v_priv) THEN
            RAISE EXCEPTION '%: % に列 % の % 権限が残っています', v_tbl, v_role, v_col, v_priv;
          END IF;
        END LOOP;
      END LOOP;
    END LOOP;

    -- create_order_with_details: anon は不可
    IF v_role = 'anon' AND has_function_privilege(v_role, v_fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'create_order_with_details: anon に EXECUTE が残っています。aclexplode で確認し、その grantor で REVOKE する';
    END IF;
  END LOOP;

  -- 残すべき権限
  IF NOT has_table_privilege('authenticated', 'public.orders', 'SELECT') THEN
    RAISE EXCEPTION 'orders: authenticated の SELECT 権限がありません';
  END IF;
  IF NOT has_table_privilege('authenticated', 'public.orders_detail', 'SELECT') THEN
    RAISE EXCEPTION 'orders_detail: authenticated の SELECT 権限がありません';
  END IF;
  FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'DELETE'] LOOP
    IF NOT has_table_privilege('service_role', 'public.orders', v_priv) THEN
      RAISE EXCEPTION 'orders: service_role の % 権限がありません', v_priv;
    END IF;
  END LOOP;

  -- ポリシー
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'orders' AND cmd IN ('INSERT', 'ALL')
  ) THEN
    RAISE EXCEPTION 'orders: INSERT（または ALL）のポリシーが残っています';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'orders' AND cmd = 'SELECT'
  ) THEN
    RAISE EXCEPTION 'orders: SELECT のポリシーがありません';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'orders_detail' AND cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL')
  ) THEN
    RAISE EXCEPTION 'orders_detail: INSERT / UPDATE / DELETE（または ALL）のポリシーがあります';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'orders_detail' AND cmd = 'SELECT'
  ) THEN
    RAISE EXCEPTION 'orders_detail: SELECT のポリシーがありません';
  END IF;

  -- 防御トリガーと RLS
  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
     WHERE tgrelid = 'public.orders'::regclass
       AND tgname = 'trg_orders_guard_update'
       AND NOT tgisinternal
  ) THEN
    RAISE EXCEPTION 'orders: 防御トリガー trg_orders_guard_update がありません';
  END IF;
  FOREACH v_tbl IN ARRAY ARRAY['orders', 'orders_detail'] LOOP
    IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = format('public.%I', v_tbl)::regclass) THEN
      RAISE EXCEPTION '%: RLS が無効です', v_tbl;
    END IF;
  END LOOP;

  -- create_order_with_details の EXECUTE
  IF EXISTS (
    SELECT 1
    FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) AS a
    WHERE p.oid = v_fn::regprocedure
      AND a.grantee = 0
      AND a.privilege_type = 'EXECUTE'
  ) THEN
    RAISE EXCEPTION 'create_order_with_details: PUBLIC に EXECUTE が残っています';
  END IF;
  IF NOT has_function_privilege('authenticated', v_fn, 'EXECUTE') THEN
    RAISE EXCEPTION 'create_order_with_details: authenticated に EXECUTE がありません';
  END IF;
  IF NOT has_function_privilege('service_role', v_fn, 'EXECUTE') THEN
    RAISE EXCEPTION 'create_order_with_details: service_role に EXECUTE がありません';
  END IF;

  -- create_order_with_details のオーバーロードは 1 つだけ
  IF (SELECT count(*) FROM pg_proc
       WHERE pronamespace = 'public'::regnamespace AND proname = 'create_order_with_details') <> 1 THEN
    RAISE EXCEPTION 'create_order_with_details: オーバーロードが 1 つではありません';
  END IF;

  -- 保守用の関数: PUBLIC・anon・authenticated に EXECUTE が無く、service_role にある
  FOREACH v_maint IN ARRAY ARRAY[
    'public.archive_old_orders(integer)',
    'public.archive_old_star_usage(integer)',
    'public.cleanup_expired_user_tickets(integer)',
    'public.cleanup_abandoned_carts(integer)',
    'public.cleanup_expired_pre_signup_users(integer)',
    'public.cleanup_email_check_rate_limits(integer)'
  ] LOOP
    IF EXISTS (
      SELECT 1
      FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) AS a
      WHERE p.oid = v_maint::regprocedure
        AND a.grantee = 0
        AND a.privilege_type = 'EXECUTE'
    ) THEN
      RAISE EXCEPTION '%: PUBLIC に EXECUTE が残っています', v_maint;
    END IF;
    FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
      IF has_function_privilege(v_role, v_maint, 'EXECUTE') THEN
        RAISE EXCEPTION '%: % に EXECUTE が残っています', v_maint, v_role;
      END IF;
    END LOOP;
    IF NOT has_function_privilege('service_role', v_maint, 'EXECUTE') THEN
      RAISE EXCEPTION '%: service_role に EXECUTE がありません', v_maint;
    END IF;
  END LOOP;

  -- アーカイブ 2 テーブルの RLS
  FOREACH v_tbl IN ARRAY ARRAY['orders_archive', 'orders_detail_archive'] LOOP
    IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = format('public.%I', v_tbl)::regclass) THEN
      RAISE EXCEPTION '%: RLS が無効です', v_tbl;
    END IF;
  END LOOP;
END
$do$;
