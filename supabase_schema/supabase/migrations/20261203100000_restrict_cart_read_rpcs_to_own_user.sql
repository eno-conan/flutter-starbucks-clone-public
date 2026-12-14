-- Issue #1373（#1239 の候補 3）: カートの読み取り RPC 3 つを、本人の user_id でしか使えないようにする
--
-- 変更前の問題:
--   get_cart_details(input_user_id) / get_cart_with_store(p_user_id) /
--   get_select_store_drive_thru_status(p_user_id) は SECURITY DEFINER で RLS を迂回する。
--   引数のユーザー ID が呼び出し元（auth.uid()）と一致するかを見ていないため、
--   他人のユーザー ID（UUID）を渡すと、他人のカートの中身・選択中の店舗・支払い方法を
--   /rest/v1/rpc/<関数名> から読める可能性がある。
--   また、EXECUTE は PUBLIC に付いたままの見込みで、未ログイン（anon）でも呼べる。
--
-- このマイグレーション（20261031120100_restrict_get_store_order_list_to_own_user.sql と同じ方式）:
--   1. 本体に「引数のユーザー ID = auth.uid()」の条件を足す。一致しないと 0 行を返す（例外にはしない）。
--      引数は残す（古い版のアプリは自分のユーザー ID を渡すので、動きは変わらない）。
--   2. EXECUTE を PUBLIC・anon から外し、authenticated と service_role にだけ付与する。
--      外した結果が残っていないことを検証し、残っていたら例外にしてロールバックする。
--
-- アプリの正規経路への影響: なし。
--   呼び出し元は OrderRepository.getCartWithStore / getCartDetails と
--   CartRepository.isStoreDriveThruAvailable だけで、どれも、ログイン中のユーザー自身の ID
--   （currentUser.id）を渡す。ログイン済み（authenticated）で呼ぶ。匿名サインインは使っていない。
-- 既存行への影響: なし（関数の本体と権限のみ。テーブルは変えない）。
-- 戻り値の列・型・順序: 変えない（get_cart_details は 20261023120000、get_cart_with_store は
--   20260221140000、get_select_store_drive_thru_status は 20260820020409 と同じ）。
-- search_path: 'public' のまま（SECURITY DEFINER）。
-- 再実行: CREATE OR REPLACE / REVOKE / GRANT は冪等。

CREATE OR REPLACE FUNCTION public.get_cart_details(input_user_id uuid)
 RETURNS TABLE(
   item_index integer, product_id integer, product_name text,
   temperature_type_id integer, type_name text, size_id integer,
   size_name text, count integer, subtotal_without_tax integer,
   product_image_path text
 )
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY
  SELECT
    cd.item_index, cd.product_id, p.product_name,
    cd.temperature_type_id, tt.type_name, cd.size_id,
    s.size_name, cd.count, cd.subtotal_without_tax,
    p.product_image_path::text
  FROM carts_detail cd
  INNER JOIN products p ON cd.product_id = p.product_id
  INNER JOIN temperature_types tt ON cd.temperature_type_id = tt.temperature_type_id
  INNER JOIN sizes s ON cd.size_id = s.size_id
  WHERE cd.user_id = input_user_id
    AND input_user_id = (SELECT auth.uid())
  ORDER BY cd.item_index;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_cart_with_store(p_user_id uuid)
 RETURNS TABLE(
   user_id uuid, store_number character, payment_method text,
   created_at timestamp with time zone, updated_at timestamp with time zone,
   usage smallint, store_name text, address text
 )
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  return query
  select
    c.user_id, c.store_number, c.payment_method,
    c.created_at, c.updated_at, c.usage,
    s.store_name, s.address
  from carts c
  inner join stores s on c.store_number = s.store_number
  where c.user_id = p_user_id
    and p_user_id = (select auth.uid());
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_select_store_drive_thru_status(p_user_id uuid)
 RETURNS TABLE(store_number character, is_drive_thru_available boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY
  SELECT s.store_number, s.is_drive_thru_available
  FROM public.stores s
  JOIN public.carts c ON c.store_number = s.store_number
  WHERE c.user_id = p_user_id
    AND p_user_id = (SELECT auth.uid());
END;
$function$;

REVOKE ALL ON FUNCTION public.get_cart_details(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_cart_details(uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_cart_with_store(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_cart_with_store(uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_select_store_drive_thru_status(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_select_store_drive_thru_status(uuid) TO authenticated, service_role;

-- 検証: anon・PUBLIC の EXECUTE が残っていたら例外にして、トランザクションごとロールバックする
-- （別の grantor が付与した ACL は上の REVOKE で外れないことがある。db push が無音で不完全に終わらないようにする）
DO $do$
DECLARE
  v_fn text;
BEGIN
  FOREACH v_fn IN ARRAY ARRAY[
    'public.get_cart_details(uuid)',
    'public.get_cart_with_store(uuid)',
    'public.get_select_store_drive_thru_status(uuid)'
  ] LOOP
    IF has_function_privilege('anon', v_fn, 'EXECUTE') THEN
      RAISE EXCEPTION '%: anon に EXECUTE が残っています。aclexplode で確認し、その grantor で REVOKE する', v_fn;
    END IF;

    IF EXISTS (
      SELECT 1
      FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) AS a
      WHERE p.oid = v_fn::regprocedure
        AND a.grantee = 0
        AND a.privilege_type = 'EXECUTE'
    ) THEN
      RAISE EXCEPTION '%: PUBLIC に EXECUTE が残っています', v_fn;
    END IF;

    IF NOT has_function_privilege('authenticated', v_fn, 'EXECUTE') THEN
      RAISE EXCEPTION '%: authenticated に EXECUTE がありません', v_fn;
    END IF;

    IF NOT has_function_privilege('service_role', v_fn, 'EXECUTE') THEN
      RAISE EXCEPTION '%: service_role に EXECUTE がありません', v_fn;
    END IF;
  END LOOP;
END
$do$;

COMMENT ON FUNCTION public.get_cart_details(uuid) IS
  'ログイン中の本人のカートの明細を取得する。引数の user_id が auth.uid() と一致しないときは 0 行を返す。'
  '実行できるのは authenticated と service_role（service_role は auth.uid() が NULL のため、常に 0 行）。Issue #1373。';

COMMENT ON FUNCTION public.get_cart_with_store(uuid) IS
  'ログイン中の本人のカートの概要（店舗名・住所つき）を取得する。引数の user_id が auth.uid() と一致しないときは 0 行を返す。'
  '実行できるのは authenticated と service_role（service_role は auth.uid() が NULL のため、常に 0 行）。Issue #1373。';

COMMENT ON FUNCTION public.get_select_store_drive_thru_status(uuid) IS
  'ログイン中の本人がカートで選んだ店舗の、ドライブスルー可否を取得する。引数の user_id が auth.uid() と一致しないときは 0 行を返す。'
  '実行できるのは authenticated と service_role（service_role は auth.uid() が NULL のため、常に 0 行）。Issue #1373。';
