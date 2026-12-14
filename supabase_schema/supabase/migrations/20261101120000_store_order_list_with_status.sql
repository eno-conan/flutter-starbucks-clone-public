-- 設計書 0011（店舗側の注文詳細）: get_store_order_list が状態・注文時刻・利用区分を返すようにする
-- （Issue #1072 の続きではなく、docs/content/design/0011-store-order-detail.md の 3.3）
--
-- 変更前の問題:
--   1. 戻り値に provided_status が無く、状態での絞り込みも無い。受取済・キャンセルの注文まで返り、
--      アプリは注文の状態を読めない。
--   2. 戻り値の列名が eat_in_takeout のままで、Dart 側（StoreOrder）は item['usage'] を読む。
--      列名が合わず、利用区分が常に 0 になる。
--   3. 注文時刻（created_at）を返さず、並びも決まっていない。
--
-- このマイグレーション:
--   1. 戻り値を作り直す: usage（integer）・provided_status・created_at を追加し、eat_in_takeout は廃止する。
--   2. provided_status が pending / preparing の注文だけを返す（provided / cancelled は返さない）。
--   3. 並びを created_at ASC, order_id, 明細 id にする（古い注文が先。アプリは行を注文単位にまとめるとき、この順を保つ）。
--   4. 維持するもの: SECURITY DEFINER / SET search_path TO 'public' /
--      「sp.user_id = p_user_id AND p_user_id = (SELECT auth.uid())」（#1072 の本人確認）。
--   5. 戻り値の列の型が変わるため、CREATE OR REPLACE ではなく DROP FUNCTION → CREATE FUNCTION にする。
--      DROP で権限が消えるので、REVOKE / GRANT を付け直し、anon / PUBLIC に残っていないことを検証する。
--
-- アプリの正規経路への影響:
--   呼び出し元は StoreOrderRepository.getStoreOrders(userId) だけ。列名 usage への読み替えと
--   provided_status・created_at の利用は、同じ設計書 0011 の Flutter 側の変更で行う。
--   古い版のアプリは usage を読むため、これまでも利用区分は 0 だった（悪化しない）。
-- 既存行への影響: なし（関数の定義と権限のみ。テーブルは変えない）。
-- 戻し方: 前の版（20261031120100_restrict_get_store_order_list_to_self.sql の定義）に戻す
--   マイグレーションを足す。このファイルは書き換えない。
-- 再実行: DROP FUNCTION IF EXISTS / REVOKE / GRANT は冪等。

DROP FUNCTION IF EXISTS public.get_store_order_list(uuid);

CREATE FUNCTION public.get_store_order_list(p_user_id uuid)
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
  '店舗スタッフ（store_profiles に紐づくユーザー）が、自分の店舗の未提供の注文（pending / preparing）一覧を、'
  '古い順に取得する。状態（provided_status）・注文時刻（created_at）・利用区分（usage）を含む。'
  '呼び出し元の auth.uid() と p_user_id が一致しないときは 0 行を返す。実行できるのは authenticated と service_role。'
  'SECURITY DEFINER は作成時から（Issue #1072 では変えない）。RLS を迂回するため、'
  '呼び出し元の確認を本体の auth.uid() で行い、本人の店舗の行だけを返す。';
