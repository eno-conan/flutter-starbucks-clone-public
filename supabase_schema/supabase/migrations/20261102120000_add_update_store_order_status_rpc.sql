-- Issue #1201（段階 1）: orders の UPDATE の穴を、RPC と防御トリガーで塞ぐ
--
-- 変更前の問題:
--   orders の UPDATE のポリシー update_own_or_store_orders（20260310000003_fix_rls_auth_initplan.sql）は
--   USING だけで、WITH CHECK も列の制限も無い。そのため REST（/rest/v1/orders）から次ができる。
--     1. 店舗の担当者が orders.user_id を書き換え、pushNotify（record.user_id の FCM トークンへ送る）で
--        任意の利用者に通知を出せる。
--     2. 注文者本人が、自分の注文の provided_status・金額・store_number を更新できる。
--     3. provided / preparing から pending に戻して再度 preparing にすると、Push が再送される
--        （通知の契機は pending -> preparing）。
--
-- このマイグレーション（段階 1。UPDATE のポリシーは変えない）:
--   1. RPC update_store_order_status(p_order_id, p_from, p_to) を追加する。
--      店舗の担当者だけが、自店の注文を pending -> preparing / preparing -> provided に進められる。
--      provided_status 以外の列は書かない。
--   2. 防御トリガー trg_orders_guard_update（BEFORE UPDATE）を追加する。REST・RPC・service_role の
--      どの経路でも、次を強制する。
--        - 不変の列（id・order_id・store_number・usage・order_type・pickup_number・金額・税率・
--          payment_method・created_at）は変えられない。
--        - user_id は、非 NULL への書き換えを拒否する。NULL にできるのは、クライアント以外の DB ロール
--          （auth.users 削除の連鎖更新・service_role・SQL 直実行）か、本人（auth.uid() = OLD.user_id）だけ。
--          ※ 本人が自分の user_id を NULL にできる挙動は、段階 2 の論点として残す。
--        - provided_status は pending -> preparing と preparing -> provided だけ。
--          クライアント（current_user が anon / authenticated）は、OLD.store_number の担当者であることも必要。
--          クライアントかどうかは JWT の設定値ではなく実際の DB ロールで判定する（PostgREST の SET LOCAL ROLE）。
--      pending に戻せないので、Push の再送も止まる。
--   段階 2 で、UPDATE のポリシーを外し、RPC だけを正規経路にする（本マイグレーションの対象外）。
--
-- アプリの正規経路への影響: なし。
--   配布済みの旧アプリは REST の UPDATE（担当者の pending -> preparing と preparing -> provided）で
--   更新しており、ポリシーを変えないので、そのまま通る（トリガーが許す遷移と同じ）。
--   AFTER UPDATE の trg_orders_update_push_notify（20261031120000）は変えない。
--   アーカイブ（DELETE FROM orders と INSERT INTO orders_archive）は UPDATE ではないので影響しない。
-- 既存行への影響: なし（関数とトリガーの追加のみ。データは変えない）。
-- 戻し方: 新しいマイグレーションで、次を実行する。
--   DROP TRIGGER IF EXISTS trg_orders_guard_update ON public.orders;
--   DROP FUNCTION IF EXISTS public.guard_orders_update();
--   DROP FUNCTION IF EXISTS public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum);
-- 再実行: CREATE OR REPLACE / DROP TRIGGER IF EXISTS / REVOKE / GRANT は冪等。

-- ---------------------------------------------------------------------------
-- 1. RPC: update_store_order_status
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_store_order_status(
  p_order_id varchar,
  p_from public.provided_status_enum,
  p_to public.provided_status_enum
)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_current public.provided_status_enum;
BEGIN
  IF (SELECT auth.uid()) IS NULL THEN
    RAISE EXCEPTION 'ログインが必要です' USING ERRCODE = '42501';
  END IF;

  -- NULL は比較が NULL になり、遷移の検証と競合の検知を素通りするため、先に拒否する
  -- （PostgREST は JSON の null を渡せる）。p_order_id が NULL のときは、下の検索が 0 行になり P0002
  IF p_from IS NULL OR p_to IS NULL THEN
    RAISE EXCEPTION '許可されていない状態の遷移です' USING ERRCODE = '22023';
  END IF;

  IF (
    (p_from = 'pending' AND p_to = 'preparing')
    OR (p_from = 'preparing' AND p_to = 'provided')
  ) IS NOT TRUE THEN
    RAISE EXCEPTION '許可されていない状態の遷移です' USING ERRCODE = '22023';
  END IF;

  -- 自店の担当者の注文だけを、行ロックして読む。
  -- 注文が無い場合と他店の注文の場合は同じ結果にして、注文 ID の存在を探らせない。
  SELECT o.provided_status
    INTO v_current
    FROM orders o
   WHERE o.order_id = p_order_id
     AND EXISTS (
       SELECT 1
         FROM store_profiles sp
        WHERE sp.user_id = (SELECT auth.uid())
          AND sp.store_number = o.store_number
     )
     FOR UPDATE OF o;

  IF NOT FOUND THEN
    RAISE EXCEPTION '対象の注文がありません' USING ERRCODE = 'P0002';
  END IF;

  IF v_current IS DISTINCT FROM p_from THEN
    RAISE EXCEPTION '注文の状態が変わっています' USING ERRCODE = '55000';
  END IF;

  -- provided_status 以外の列は書かない（updated_at は orders_updated_at が入れる）
  UPDATE orders
     SET provided_status = p_to
   WHERE order_id = p_order_id;
END;
$function$
;

REVOKE ALL ON FUNCTION public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum)
  TO authenticated, service_role;

DO $do$
BEGIN
  IF has_function_privilege('anon',
       'public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum)',
       'EXECUTE') THEN
    RAISE EXCEPTION 'update_store_order_status: anon に EXECUTE が残っています。aclexplode で確認し、その grantor で REVOKE する';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) AS a
    WHERE p.oid = 'public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum)'::regprocedure
      AND a.grantee = 0
      AND a.privilege_type = 'EXECUTE'
  ) THEN
    RAISE EXCEPTION 'update_store_order_status: PUBLIC に EXECUTE が残っています';
  END IF;

  IF NOT has_function_privilege('authenticated',
       'public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum)',
       'EXECUTE') THEN
    RAISE EXCEPTION 'update_store_order_status: authenticated に EXECUTE がありません';
  END IF;

  IF NOT has_function_privilege('service_role',
       'public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum)',
       'EXECUTE') THEN
    RAISE EXCEPTION 'update_store_order_status: service_role に EXECUTE がありません';
  END IF;
END
$do$;

COMMENT ON FUNCTION public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum) IS
  '店舗の担当者（store_profiles）が、自店の注文の provided_status を pending -> preparing / preparing -> provided に進める。'
  '注文が無い・他店の注文・p_order_id が NULL は P0002、未ログインは 42501、許可されない遷移（p_from / p_to が NULL を含む）は 22023、p_from が現在の状態と違うときは 55000。'
  'SECURITY DEFINER が必要な理由: orders の RLS を迂回して行ロックと更新を一度に行うため。'
  '迂回する代わりに、本体で auth.uid() が注文の店舗の担当者かを確認し、provided_status 以外の列は書かない（Issue #1201）。';

-- ---------------------------------------------------------------------------
-- 2. 防御トリガー: guard_orders_update
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_orders_update()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO 'public'
AS $function$
DECLARE
  -- クライアントかどうかは、JWT の設定値（auth.role() が読む GUC）ではなく、実際の DB ロールで判定する。
  -- PostgREST はリクエストごとに SET LOCAL ROLE で、JWT の role に対応する DB ロール（anon / authenticated）へ
  -- 切り替える。current_user はクライアントが GUC を操作しても変わらず、肯定条件で判定できる（fail-closed）。
  --   REST の UPDATE          : anon / authenticated -> クライアント（担当者・本人の確認が効く）
  --   RPC（SECURITY DEFINER） : 関数の所有者 -> 対象外（RPC の本体が担当者の確認と行ロックを済ませている）
  --   auth.users 削除の連鎖更新: テーブルの所有者 -> 対象外（user_id を NULL にできる）
  --   service_role / postgres : 対象外（不変の列・user_id の非 NULL 書き換え・遷移の制限は効く）
  v_is_client boolean := current_user IN ('anon', 'authenticated');
BEGIN
  -- 1. 不変の列（updated_at と provided_status と user_id は別に扱う）
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.order_id IS DISTINCT FROM OLD.order_id
     OR NEW.store_number IS DISTINCT FROM OLD.store_number
     OR NEW.usage IS DISTINCT FROM OLD.usage
     OR NEW.order_type IS DISTINCT FROM OLD.order_type
     OR NEW.pickup_number IS DISTINCT FROM OLD.pickup_number
     OR NEW.price_without_tax IS DISTINCT FROM OLD.price_without_tax
     OR NEW.price_with_tax IS DISTINCT FROM OLD.price_with_tax
     OR NEW.tax_rate IS DISTINCT FROM OLD.tax_rate
     OR NEW.payment_method IS DISTINCT FROM OLD.payment_method
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'orders: 注文の内容は変更できません' USING ERRCODE = '42501';
  END IF;

  -- 2. user_id: 非 NULL への書き換えは拒否する。
  --    NULL にできるのは、クライアント以外の役割（auth.users 削除の ON DELETE SET NULL など）か、本人だけ
  IF NEW.user_id IS DISTINCT FROM OLD.user_id THEN
    IF NEW.user_id IS NOT NULL THEN
      RAISE EXCEPTION 'orders: 注文者は変更できません' USING ERRCODE = '42501';
    END IF;
    IF v_is_client AND auth.uid() IS DISTINCT FROM OLD.user_id THEN
      RAISE EXCEPTION 'orders: 注文者は変更できません' USING ERRCODE = '42501';
    END IF;
  END IF;

  -- 3. provided_status: pending -> preparing と preparing -> provided だけ
  IF NEW.provided_status IS DISTINCT FROM OLD.provided_status THEN
    IF NOT (
      (OLD.provided_status = 'pending' AND NEW.provided_status = 'preparing')
      OR (OLD.provided_status = 'preparing' AND NEW.provided_status = 'provided')
    ) THEN
      RAISE EXCEPTION 'orders: 許可されていない状態の遷移です' USING ERRCODE = '22023';
    END IF;

    IF v_is_client AND NOT EXISTS (
      SELECT 1
        FROM store_profiles sp
       WHERE sp.user_id = (SELECT auth.uid())
         AND sp.store_number = OLD.store_number
    ) THEN
      RAISE EXCEPTION 'orders: この注文の状態は更新できません' USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$
;

DROP TRIGGER IF EXISTS trg_orders_guard_update ON public.orders;
CREATE TRIGGER trg_orders_guard_update
  BEFORE UPDATE ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_orders_update();

COMMENT ON FUNCTION public.guard_orders_update() IS
  'orders の UPDATE の防御（Issue #1201）。REST・RPC・service_role のどの経路でも、'
  '注文の内容（金額・店舗・受取番号など）の変更と user_id の書き換えを拒否し、'
  'provided_status は pending -> preparing / preparing -> provided だけを許す。'
  'クライアント（current_user が anon / authenticated。PostgREST の SET LOCAL ROLE で決まり、JWT の設定値は見ない）は、注文の店舗の担当者であることも必要。'
  'SECURITY INVOKER: store_profiles は本人の行だけ読めれば足りるため、権限を上げない。';
