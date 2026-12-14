-- Issue #1201（段階 2）: orders の UPDATE のポリシーと権限を外し、RPC だけを正規経路にする
--
-- ###########################################################################
-- # 適用の前提（必ず確認する）
-- #   全店舗の端末が、状態更新を RPC update_store_order_status 経由に切り替えた新しいアプリ
-- #   （#1212 の変更を含む版）になってから適用する。
-- #   旧アプリの REST（/rest/v1/orders）の UPDATE は、このマイグレーションのあと
-- #   42501（permission denied for table orders）で失敗する。旧アプリが残っていると、
-- #   その端末では注文の状態（preparing / provided）を更新できなくなる。
-- ###########################################################################
--
-- 変更前の問題:
--   段階 1（20261102120000_add_update_store_order_status_rpc.sql）で、RPC と防御トリガー
--   trg_orders_guard_update を入れ、アプリの状態更新を RPC に切り替えた。しかし旧アプリ向けに、
--   UPDATE のポリシー update_own_or_store_orders（20260310000003_fix_rls_auth_initplan.sql）と、
--   anon / authenticated へのテーブル単位の UPDATE 権限（20250315231121_create_orders_table.sql）が
--   残っている。REST から直接更新できる経路が残る限り、防御がトリガー 1 層だけになる。
--
-- このマイグレーション:
--   1. DROP POLICY update_own_or_store_orders（UPDATE のポリシーが無くなる）。
--   2. REVOKE UPDATE ON public.orders FROM PUBLIC, anon, authenticated。
--      （テーブルへの REVOKE は、同種の列単位の権限も各列から外す。PostgreSQL 16 で実測）
--   3. DO ブロックで、結果を検証する（列単位の UPDATE 権限が残っていないこと、service_role の UPDATE 権限、
--      UPDATE / ALL のポリシーが無いこと、防御トリガーが残っていること）。違えば例外にして適用を止める。
--   SELECT・INSERT・DELETE のポリシーと権限、RLS の有効化は変えない。
--   防御トリガー trg_orders_guard_update は残す（権限が将来誤って付いた場合の多層防御）。
--
-- アプリの正規経路への影響: なし（適用の前提を満たしている場合）。
--   状態更新は RPC update_store_order_status（SECURITY DEFINER。所有者の権限で動く）だけで、
--   UPDATE 権限の撤去の影響を受けない。ほかに orders を UPDATE する経路も影響を受けない。
--     - auth.users 削除による ON DELETE SET NULL の連鎖更新: テーブルの所有者として動く。
--     - service_role: 権限を残す。いま orders を UPDATE する Edge Function は無く、将来の運用・
--       手動修正のため。防御トリガー trg_orders_guard_update は service_role にも効く。
--     - アーカイブ: DELETE と INSERT のみ（UPDATE ではない）。
-- 既存行への影響: なし（ポリシーと権限の変更のみ。データは変えない）。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（そのままコピーして使える）。
--   DROP POLICY IF EXISTS "update_own_or_store_orders" ON public.orders;
--   CREATE POLICY "update_own_or_store_orders"
--     ON public.orders
--     AS permissive
--     FOR UPDATE
--     TO public
--     USING ((
--       ((select auth.uid()) = user_id)
--       OR (EXISTS (
--         SELECT 1
--         FROM store_profiles
--         WHERE (
--           (store_profiles.user_id = (select auth.uid()))
--           AND (store_profiles.store_number = orders.store_number)
--         )
--       ))
--     ));
--   GRANT UPDATE ON TABLE public.orders TO anon, authenticated;
--   戻しても防御トリガーは効く（担当者の pending -> preparing -> provided だけが通る）。
--   戻す前に、なぜ必要かを Issue に残す。
-- 再実行: DROP POLICY IF EXISTS と REVOKE は冪等。COMMENT ON TABLE は変えない（定義書の自動生成に影響するため）。

-- ---------------------------------------------------------------------------
-- 1. UPDATE のポリシーを外す
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "update_own_or_store_orders" ON public.orders;

-- ---------------------------------------------------------------------------
-- 2. UPDATE 権限を外す（service_role と所有者は残る）
-- ---------------------------------------------------------------------------
REVOKE UPDATE ON TABLE public.orders FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. 検証
-- ---------------------------------------------------------------------------
DO $do$
DECLARE
  v_role text;
  v_col text;
BEGIN
  -- テーブル単位・列単位のどちらでも、anon / authenticated に UPDATE が残っていないこと
  -- （has_column_privilege はテーブル単位の権限も含めて判定する）
  FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    FOR v_col IN
      SELECT a.attname
        FROM pg_attribute a
       WHERE a.attrelid = 'public.orders'::regclass
         AND a.attnum > 0
         AND NOT a.attisdropped
    LOOP
      IF has_column_privilege(v_role, 'public.orders', v_col, 'UPDATE') THEN
        RAISE EXCEPTION 'orders: % に列 % の UPDATE 権限が残っています', v_role, v_col;
      END IF;
    END LOOP;
  END LOOP;

  IF NOT has_table_privilege('service_role', 'public.orders', 'UPDATE') THEN
    RAISE EXCEPTION 'orders: service_role の UPDATE 権限がありません';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM pg_policies
     WHERE schemaname = 'public'
       AND tablename = 'orders'
       AND cmd IN ('UPDATE', 'ALL')
  ) THEN
    RAISE EXCEPTION 'orders: UPDATE（または ALL）のポリシーが残っています';
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM pg_trigger
     WHERE tgrelid = 'public.orders'::regclass
       AND tgname = 'trg_orders_guard_update'
       AND NOT tgisinternal
  ) THEN
    RAISE EXCEPTION 'orders: 防御トリガー trg_orders_guard_update がありません';
  END IF;
END
$do$;
