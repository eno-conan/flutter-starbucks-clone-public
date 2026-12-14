-- Issue #1072: get_store_order_list を、本人の user_id でしか使えないようにする
--
-- 変更前の問題:
--   get_store_order_list(p_user_id) は SECURITY DEFINER で RLS を迂回する。
--   引数の p_user_id が呼び出し元（auth.uid()）と一致するかを見ていないため、
--   店舗スタッフの user_id を知っていれば、他人が /rest/v1/rpc/get_store_order_list から
--   その店舗の注文（受取番号・商品名・数量）を読める。
--   また、関数の EXECUTE は PUBLIC に付いたままの見込みで、未ログイン（anon）でも呼べる。
--
-- このマイグレーション:
--   1. 本体に「p_user_id = auth.uid()」の条件を足す。一致しないと 0 行を返す（例外にはしない）。
--      引数 p_user_id は残す（古い版のアプリは自分の user_id を渡すので、動きは変わらない）。
--   2. EXECUTE を PUBLIC・anon から外し、authenticated と service_role にだけ付与する。
--      外した結果が残っていないことを検証し、残っていたら例外にしてロールバックする。
--
-- アプリの正規経路への影響: なし。
--   呼び出し元は StoreOrderRepository.getStoreOrders(userId) だけで、userId は
--   ログイン中のユーザー自身（AuthService.getUserId()）。ログイン済み（authenticated）で呼ぶ。
-- 既存行への影響: なし（関数の本体と権限のみ。テーブルは変えない）。
-- 戻り値の列: 変えない（20260820100002_step3_order_history_snapshot.sql と同じ）。
-- 再実行: CREATE OR REPLACE / REVOKE / GRANT は冪等。

CREATE OR REPLACE FUNCTION public.get_store_order_list(p_user_id uuid)
 RETURNS TABLE(
   order_id character varying, store_number character varying, store_name character varying,
   eat_in_takeout character varying, pickup_number character varying, detail_id uuid,
   product_name character varying, temperature_type character varying,
   size_name character varying, count integer
 )
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
SELECT
  o.order_id::VARCHAR,
  o.store_number::VARCHAR,
  st.store_name::VARCHAR,
  o.usage::VARCHAR,
  o.pickup_number::VARCHAR,
  od.id::UUID,
  od.product_name::VARCHAR,
  tt.type_name::VARCHAR AS temperature_type,
  s.size_name::VARCHAR,
  od.count::INTEGER
FROM orders o
JOIN orders_detail od ON o.order_id = od.order_id
JOIN store_profiles sp ON o.store_number = sp.store_number
JOIN temperature_types tt ON od.temperature_type_id = tt.temperature_type_id
JOIN sizes s ON od.size_id = s.size_id
JOIN stores st ON o.store_number = st.store_number
WHERE sp.user_id = p_user_id
  AND p_user_id = (SELECT auth.uid());
$function$
;

REVOKE ALL ON FUNCTION public.get_store_order_list(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_store_order_list(uuid) TO authenticated, service_role;

DO $do$
BEGIN
  IF has_function_privilege('anon', 'public.get_store_order_list(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'get_store_order_list: anon に EXECUTE が残っています。aclexplode で確認し、その grantor で REVOKE する';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) AS a
    WHERE p.oid = 'public.get_store_order_list(uuid)'::regprocedure
      AND a.grantee = 0
      AND a.privilege_type = 'EXECUTE'
  ) THEN
    RAISE EXCEPTION 'get_store_order_list: PUBLIC に EXECUTE が残っています';
  END IF;

  IF NOT has_function_privilege('authenticated', 'public.get_store_order_list(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'get_store_order_list: authenticated に EXECUTE がありません';
  END IF;

  IF NOT has_function_privilege('service_role', 'public.get_store_order_list(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'get_store_order_list: service_role に EXECUTE がありません';
  END IF;
END
$do$;

COMMENT ON FUNCTION public.get_store_order_list(uuid) IS
  '店舗スタッフ（store_profiles に紐づくユーザー）が、自分の店舗の注文一覧を取得する。'
  '呼び出し元の auth.uid() と p_user_id が一致しないときは 0 行を返す。実行できるのは authenticated と service_role。'
  'SECURITY DEFINER は作成時から（Issue #1072 では変えない）。RLS を迂回するため、'
  '呼び出し元の確認を本体の auth.uid() で行い、本人の店舗の行だけを返す。';
