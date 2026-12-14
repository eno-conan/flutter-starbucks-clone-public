-- Issue #1382（#1239 の候補 5）: archive_old_orders / archive_old_star_usage に、保持月数の下限の検査を入れる
--
-- 変更前の問題:
--   p_retention_months の下限を検査していない。0 や負の値を渡すと、cutoff（NOW() - p_retention_months か月）が
--   現在以降になり、orders・orders_detail・star_acquisitions・star_usage の全件をアーカイブへ移して削除する。
--   呼べるのは service_role だけ（20261102150000 で anon・authenticated・PUBLIC の EXECUTE を外した）。
--   通常は月次の cron（archive_old_orders(18)・archive_old_star_usage(18)）だけが呼ぶ。
--   service_role か Dashboard から、誤って小さい値を渡す事故への、多層防御。
--
-- このマイグレーション:
--   2 関数の本体の先頭に、p_retention_months が NULL か 0 以下なら例外にする検査を足す
--   （ERRCODE 22023、日本語の文言。例外にするので、トランザクションごとロールバックされ、行は消えない）。
--   本体のほかの部分・引数・戻り値・SECURITY DEFINER・search_path は、直前の定義から変えない
--   （archive_old_orders は 20260820100002、archive_old_star_usage は 20260319000002）。
--
-- アプリの正規経路への影響: なし。アプリ（lib/）はこの 2 関数を呼ばない。cron の 18 は、これまでどおり動く。
-- 既存行への影響: なし（関数の本体のみ。テーブルは変えない）。
-- 権限: CREATE OR REPLACE は ACL を変えないが、末尾で、anon・authenticated・PUBLIC に EXECUTE が無く、
--   service_role にあることを検証し、違えば例外にしてロールバックする。
-- 再実行: CREATE OR REPLACE は冪等。

CREATE OR REPLACE FUNCTION public.archive_old_orders(p_retention_months integer DEFAULT 18)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_cutoff_date            timestamp with time zone;
    v_archived_orders        integer := 0;
    v_archived_details       integer := 0;
    v_archived_acquisitions  integer := 0;
    v_archived_usages        integer := 0;
BEGIN
    -- Issue #1382: 保持月数が NULL か 0 以下だと、cutoff が現在以降になり、全件をアーカイブへ移して削除してしまう
    IF p_retention_months IS NULL OR p_retention_months <= 0 THEN
        RAISE EXCEPTION '保持月数（p_retention_months）は 1 以上の整数で指定してください（指定値: %）', p_retention_months
            USING ERRCODE = '22023';
    END IF;

    v_cutoff_date := NOW() - (p_retention_months || ' months')::interval;

    -- STEP 1: star_acquisitions をアーカイブ（ordersへのFK参照があるため先に処理）
    WITH moved AS (
        INSERT INTO public.star_acquisitions_archive (
            id, user_id, order_id, category, acquired_points,
            created_at, updated_at
        )
        SELECT
            sa.id, sa.user_id, sa.order_id::text, sa.category, sa.acquired_points,
            sa.created_at, sa.updated_at
        FROM public.star_acquisitions sa
        WHERE sa.order_id IN (
            SELECT order_id FROM public.orders WHERE created_at < v_cutoff_date
        )
        ON CONFLICT (id) DO NOTHING
        RETURNING id
    )
    SELECT count(*) INTO v_archived_acquisitions FROM moved;

    DELETE FROM public.star_acquisitions
    WHERE order_id IN (
        SELECT order_id FROM public.orders WHERE created_at < v_cutoff_date
    );

    -- STEP 1-2: star_usage をアーカイブ（同じくordersへのFK参照があるため先に処理）
    WITH moved AS (
        INSERT INTO public.star_usage_archive (
            id, user_id, order_id, exchange_item_id, point_used,
            created_at, updated_at
        )
        SELECT
            su.id, su.user_id, su.order_id, su.exchange_item_id, su.point_used,
            su.created_at, su.updated_at
        FROM public.star_usage su
        WHERE su.order_id IN (
            SELECT order_id FROM public.orders WHERE created_at < v_cutoff_date
        )
        ON CONFLICT (id) DO NOTHING
        RETURNING id
    )
    SELECT count(*) INTO v_archived_usages FROM moved;

    DELETE FROM public.star_usage
    WHERE order_id IN (
        SELECT order_id FROM public.orders WHERE created_at < v_cutoff_date
    );

    -- STEP 2: orders_detail をアーカイブ
    WITH moved AS (
        INSERT INTO public.orders_detail_archive (
            id, order_id, user_id, product_id, temperature_type_id, size_id,
            count, unit_price_without_tax, subtotal_without_tax, product_name
        )
        SELECT
            od.id, od.order_id::text, od.user_id, od.product_id,
            od.temperature_type_id, od.size_id, od.count,
            od.unit_price_without_tax, od.subtotal_without_tax, od.product_name
        FROM public.orders_detail od
        WHERE od.order_id IN (
            SELECT order_id FROM public.orders WHERE created_at < v_cutoff_date
        )
        ON CONFLICT (id) DO NOTHING
        RETURNING id
    )
    SELECT count(*) INTO v_archived_details FROM moved;

    DELETE FROM public.orders_detail
    WHERE order_id IN (
        SELECT order_id FROM public.orders WHERE created_at < v_cutoff_date
    );

    -- STEP 3: orders をアーカイブ
    WITH moved AS (
        INSERT INTO public.orders_archive (
            id, order_id, user_id, store_number, usage, order_type,
            pickup_number, price_without_tax, price_with_tax, tax_rate,
            payment_method, provided_status, created_at, updated_at
        )
        SELECT
            o.id, o.order_id, o.user_id, o.store_number, o.usage, o.order_type,
            o.pickup_number, o.price_without_tax, o.price_with_tax, o.tax_rate,
            o.payment_method, o.provided_status, o.created_at, o.updated_at
        FROM public.orders o
        WHERE o.created_at < v_cutoff_date
        ON CONFLICT (id) DO NOTHING
        RETURNING id
    )
    SELECT count(*) INTO v_archived_orders FROM moved;

    DELETE FROM public.orders WHERE created_at < v_cutoff_date;

    RETURN jsonb_build_object(
        'cutoff_date',             v_cutoff_date,
        'archived_orders',         v_archived_orders,
        'archived_details',        v_archived_details,
        'archived_acquisitions',   v_archived_acquisitions,
        'archived_usages',         v_archived_usages
    );
END;
$function$
;

CREATE OR REPLACE FUNCTION public.archive_old_star_usage(
    p_retention_months integer DEFAULT 18
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
    v_cutoff_date    timestamp with time zone;
    v_archived_count integer := 0;
BEGIN
    -- Issue #1382: 保持月数が NULL か 0 以下だと、cutoff が現在以降になり、全件をアーカイブへ移して削除してしまう
    IF p_retention_months IS NULL OR p_retention_months <= 0 THEN
        RAISE EXCEPTION '保持月数（p_retention_months）は 1 以上の整数で指定してください（指定値: %）', p_retention_months
            USING ERRCODE = '22023';
    END IF;

    v_cutoff_date := NOW() - (p_retention_months || ' months')::interval;

    WITH moved AS (
        INSERT INTO public.star_usage_archive (
            id, user_id, order_id, exchange_item_id, point_used,
            created_at, updated_at
        )
        SELECT
            su.id, su.user_id, su.order_id, su.exchange_item_id, su.point_used,
            su.created_at, su.updated_at
        FROM public.star_usage su
        WHERE su.created_at < v_cutoff_date
        ON CONFLICT (id) DO NOTHING
        RETURNING id
    )
    SELECT count(*) INTO v_archived_count FROM moved;

    DELETE FROM public.star_usage WHERE created_at < v_cutoff_date;

    RETURN jsonb_build_object(
        'cutoff_date',    v_cutoff_date,
        'archived_count', v_archived_count
    );
END;
$$;

-- 検証: 権限が変わっていないこと（anon・authenticated・PUBLIC に EXECUTE が無く、service_role にある）
DO $do$
DECLARE
  v_fn text;
BEGIN
  FOREACH v_fn IN ARRAY ARRAY[
    'public.archive_old_orders(integer)',
    'public.archive_old_star_usage(integer)'
  ] LOOP
    IF has_function_privilege('anon', v_fn, 'EXECUTE') OR has_function_privilege('authenticated', v_fn, 'EXECUTE') THEN
      RAISE EXCEPTION '%: anon または authenticated に EXECUTE があります', v_fn;
    END IF;

    IF EXISTS (
      SELECT 1
      FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) AS a
      WHERE p.oid = v_fn::regprocedure
        AND a.grantee = 0
        AND a.privilege_type = 'EXECUTE'
    ) THEN
      RAISE EXCEPTION '%: PUBLIC に EXECUTE があります', v_fn;
    END IF;

    IF NOT has_function_privilege('service_role', v_fn, 'EXECUTE') THEN
      RAISE EXCEPTION '%: service_role に EXECUTE がありません', v_fn;
    END IF;
  END LOOP;
END
$do$;
