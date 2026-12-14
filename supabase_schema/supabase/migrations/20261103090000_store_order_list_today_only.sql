-- 設計書 0011（店舗側の注文一覧）: get_store_order_list が、当日（日本時間）の注文だけを返すようにする
--
-- 変更前の問題:
--   未提供（pending / preparing）の注文が、日をまたいで、すべて返る。
--   店舗側の一覧に、前日以前の注文が残り続ける。
--
-- このマイグレーション:
--   1. created_at が、日本時間（Asia/Tokyo）の当日 0:00 以降の注文だけを返す。
--      店舗ごとのタイムゾーン・営業時間は DB に無いため、既存の get_store_wait_times と同じく、
--      日本時間に固定する。
--   2. 当日の始まりは、now() を日本時間にして日付で切り捨て、日本時間のまま timestamptz に戻して求める。
--      端末の時計・タイムゾーンには依存しない。上限は付けない（created_at は DEFAULT now() で、未来にならない）。
--   3. 維持するもの: 戻り値の列・並び（created_at ASC, order_id, 明細 id）・SECURITY DEFINER・
--      SET search_path TO 'public'・「sp.user_id = p_user_id AND p_user_id = (SELECT auth.uid())」
--      （#1072 の本人確認）・provided_status の絞り込み（pending / preparing）。
--   4. 戻り値の型が変わらないため、DROP ではなく CREATE OR REPLACE にする（権限は引き継がれる）。
--      念のため、REVOKE / GRANT を付け直し、anon / PUBLIC に残っていないことを検証する。
--
-- アプリの正規経路への影響:
--   呼び出し元は StoreOrderRepository.getStoreOrders(userId) だけ。列と型は変わらないため、
--   古い版のアプリも、そのまま読める（返る行が、当日の分だけになる）。
--   前日以前の未提供の注文は、店舗側の一覧に出ず、一覧から受取済にもできなくなる（仕様として決定済み）。
--   利用者側の履歴（get_user_orders 系）には影響しない。
-- 既存行への影響: なし（関数の定義と権限のみ。テーブルは変えない）。
-- 戻し方: 前の版（20261101120000_store_order_list_with_status.sql の定義）に戻す
--   マイグレーションを足す。このファイルは書き換えない。
-- 再実行: CREATE OR REPLACE / REVOKE / GRANT は冪等。

CREATE OR REPLACE FUNCTION public.get_store_order_list(p_user_id uuid)
 RETURNS TABLE(
   order_id character varying, store_number character varying, store_name character varying,
   usage integer, pickup_number character varying, provided_status character varying,
   created_at timestamp with time zone, detail_id uuid,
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
  o.usage::INTEGER,
  o.pickup_number::VARCHAR,
  o.provided_status::VARCHAR,
  o.created_at,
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
  AND p_user_id = (SELECT auth.uid())
  AND o.provided_status IN ('pending', 'preparing')
  AND o.created_at >= (date_trunc('day', now() AT TIME ZONE 'Asia/Tokyo') AT TIME ZONE 'Asia/Tokyo')
ORDER BY o.created_at ASC, o.order_id, od.id;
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
  '店舗スタッフ（store_profiles に紐づくユーザー）が、自分の店舗の、当日（日本時間 0:00 以降）の未提供の注文（pending / preparing）一覧を、'
  '古い順に取得する。前日以前の注文は返さない。状態（provided_status）・注文時刻（created_at）・利用区分（usage）を含む。'
  '呼び出し元の auth.uid() と p_user_id が一致しないときは 0 行を返す。実行できるのは authenticated と service_role。'
  'SECURITY DEFINER は作成時から（Issue #1072 では変えない）。RLS を迂回するため、'
  '呼び出し元の確認を本体の auth.uid() で行い、本人の店舗の行だけを返す。';
