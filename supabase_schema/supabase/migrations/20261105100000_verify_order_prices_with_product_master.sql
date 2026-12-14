-- ============================================================================
-- Issue #1248: create_order_with_details が、明細の小計を商品マスタ（product_sizes.price）と照合する
--
-- 【変更前の問題】
--   #1237（20261103100000）の検証は、明細の小計の合計と税抜金額の一致までしか見ていない。
--   小計と単価はクライアントが送る値を信用していたため、認証済みのユーザーが
--   「商品の価格を無視した金額」（例: 1 杯 1 円）の注文を作れた。
--   orders_detail.unit_price_without_tax もクライアントの値（なければ 小計 / 数量）を保存していた。
--
-- 【変更内容】（引数・戻り値・SECURITY DEFINER・search_path は変えない）
--   - 既存の検証（受取番号の検査まで）のあと、INSERT の前に、明細を回す 2 回目のループを足す。
--     各明細で次の順に検査する。違反は ERRCODE 22023 の例外（文言は固定。価格や入力値を含めない）
--       1. product_id・size_id が JSON の整数
--       2. subtotal_without_tax が 0 でない
--       3. product_sizes に (product_id, size_id) がある
--       4. subtotal_without_tax = マスタの price × count
--   - orders_detail.unit_price_without_tax には、マスタの price を保存する。
--     クライアントの unit_price_without_tax は読まない。小計 = 単価 × 数量 の CHECK は常に満たされる。
--   - #1237 の既存の検証のメッセージ・順序は変えない。
--
-- 【正規の経路に影響しない理由】
--   アプリのカートの小計は、マスタの価格 × 数量で作られる前提。
--   事前検査 supabase_schema/supabase/snippets/preflight_order_prices.sql の (a)〜(c) が 0 件なら、
--   いまのカートと価格表は、新しい検証で拒否されない。
--   結果は未取得。適用前にこの SQL を本番で実行して確認する。
--   価格改定の直後にカートに残っていた古い小計の注文は拒否される（(a) で件数を見る）。
--
-- 【ここでは検査しないもの】
--   products.is_active、サイズと温度の組合せ、店舗の検証、頻度制限、数量の上限（別 Issue）
--
-- 【ロールバック】
--   20261103100000_validate_create_order_with_details.sql の create_order_with_details の本体を
--   新しいマイグレーションとして流し直す。引数の並びを変えていないので、ACL はそのまま残る。
--   適用済みのマイグレーションは書き換えない。
-- ============================================================================

CREATE OR REPLACE FUNCTION public.create_order_with_details(
  p_order_id character varying,
  p_store_number character varying,
  p_usage smallint,
  p_order_type smallint,
  p_pickup_number character varying,
  p_price_without_tax integer,
  p_price_with_tax integer,
  p_payment_method character varying,
  p_order_details jsonb,
  p_tax_rate smallint DEFAULT NULL
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id      UUID;
  v_order_result JSONB;
  v_detail       JSONB;
  v_tax_rate     SMALLINT;
  v_count        INTEGER;
  v_subtotal     INTEGER;
  v_unit_price   INTEGER;
  v_subtotal_sum BIGINT := 0;
  v_master_price INTEGER;
BEGIN
  v_user_id := auth.uid();

  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'ユーザーが認証されていません';
  END IF;

  -- ---- 入力の検証（#1214 段階 B）----

  -- 明細: 配列で 1 件以上 100 件以下。型変換の前に、形と数値の範囲を確かめる
  IF jsonb_typeof(p_order_details) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION '注文の明細が配列ではありません' USING ERRCODE = '22023';
  END IF;

  IF jsonb_array_length(p_order_details) < 1 THEN
    RAISE EXCEPTION '注文の明細がありません' USING ERRCODE = '22023';
  END IF;

  -- 件数の上限（要素ごとのループより前。小計 0 の明細を並べて行を増やされるのを防ぐ）
  IF jsonb_array_length(p_order_details) > 100 THEN
    RAISE EXCEPTION '注文の明細が多すぎます（100 件まで）' USING ERRCODE = '22023';
  END IF;

  FOR v_detail IN SELECT value FROM jsonb_array_elements(p_order_details)
  LOOP
    IF jsonb_typeof(v_detail) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION '注文の明細の要素が JSON オブジェクトではありません' USING ERRCODE = '22023';
    END IF;

    -- 整数の JSON 数値のみ（文字列・小数・負数・桁あふれを除く。9 桁以内なら integer に収まる）
    IF jsonb_typeof(v_detail->'count') IS DISTINCT FROM 'number'
       OR (v_detail->>'count') !~ '^[0-9]{1,9}$'
       OR (v_detail->>'count')::INTEGER <= 0 THEN
      RAISE EXCEPTION '明細の数量(count)は 1 以上の整数で指定してください' USING ERRCODE = '22023';
    END IF;

    IF jsonb_typeof(v_detail->'subtotal_without_tax') IS DISTINCT FROM 'number'
       OR (v_detail->>'subtotal_without_tax') !~ '^[0-9]{1,9}$' THEN
      RAISE EXCEPTION '明細の税抜小計(subtotal_without_tax)は 0 以上の整数で指定してください' USING ERRCODE = '22023';
    END IF;

    v_subtotal_sum := v_subtotal_sum + (v_detail->>'subtotal_without_tax')::BIGINT;
  END LOOP;

  -- 金額
  IF p_price_without_tax IS NULL OR p_price_without_tax <= 0 THEN
    RAISE EXCEPTION '税抜金額は 0 より大きい値で指定してください' USING ERRCODE = '22023';
  END IF;

  IF v_subtotal_sum <> p_price_without_tax THEN
    RAISE EXCEPTION '明細の税抜小計の合計と税抜金額が一致しません' USING ERRCODE = '22023';
  END IF;

  -- 税率: 利用区分から決まる（店内 = 10%、持ち帰り・ドライブスルー = 8%）
  v_tax_rate := CASE p_usage
    WHEN 1 THEN 10::SMALLINT
    WHEN 2 THEN 8::SMALLINT
    WHEN 3 THEN 8::SMALLINT
    ELSE NULL
  END;

  IF v_tax_rate IS NULL THEN
    RAISE EXCEPTION '利用区分(usage)は 1・2・3 のいずれかで指定してください' USING ERRCODE = '22023';
  END IF;

  IF p_tax_rate IS NOT NULL AND p_tax_rate <> v_tax_rate THEN
    RAISE EXCEPTION '税率が利用区分と一致しません' USING ERRCODE = '22023';
  END IF;

  -- 税額: 税抜金額 × 税率を切り捨てた値
  IF p_price_with_tax IS NULL
     OR (p_price_with_tax::BIGINT - p_price_without_tax::BIGINT)
        <> floor(p_price_without_tax::NUMERIC * v_tax_rate / 100.0) THEN
    RAISE EXCEPTION '税込金額が税抜金額と税率から計算した値と一致しません' USING ERRCODE = '22023';
  END IF;

  -- 支払方法
  IF p_payment_method IS DISTINCT FROM 'クレジットカード' THEN
    RAISE EXCEPTION '支払方法が正しくありません' USING ERRCODE = '22023';
  END IF;

  -- 受取番号
  IF p_pickup_number IS NULL OR btrim(p_pickup_number) = '' THEN
    RAISE EXCEPTION '受取番号が指定されていません' USING ERRCODE = '22023';
  END IF;

  -- 商品マスタとの照合（#1248）。上の検証がすべて通ったあとに、明細をもう一度回す
  FOR v_detail IN SELECT value FROM jsonb_array_elements(p_order_details)
  LOOP
    -- 商品IDとサイズIDは整数の JSON 数値のみ（型変換の失敗を不明瞭なエラーにしない）
    IF jsonb_typeof(v_detail->'product_id') IS DISTINCT FROM 'number'
       OR (v_detail->>'product_id') !~ '^[0-9]{1,9}$'
       OR jsonb_typeof(v_detail->'size_id') IS DISTINCT FROM 'number'
       OR (v_detail->>'size_id') !~ '^[0-9]{1,9}$' THEN
      RAISE EXCEPTION 'order_details の商品IDとサイズIDは整数で指定してください' USING ERRCODE = '22023';
    END IF;

    IF (v_detail->>'subtotal_without_tax')::BIGINT = 0 THEN
      RAISE EXCEPTION '明細の税抜小計は 0 より大きい値で指定してください' USING ERRCODE = '22023';
    END IF;

    -- 価格の根拠なので、スキーマを修飾する（search_path の pg_temp に同名のテーブルを置かれても参照しない）
    SELECT ps.price INTO v_master_price
      FROM public.product_sizes ps
     WHERE ps.product_id = (v_detail->>'product_id')::INTEGER
       AND ps.size_id    = (v_detail->>'size_id')::INTEGER;

    IF NOT FOUND THEN
      RAISE EXCEPTION '商品とサイズの組合せが見つかりません' USING ERRCODE = '22023';
    END IF;

    IF (v_detail->>'subtotal_without_tax')::BIGINT
       <> v_master_price::BIGINT * (v_detail->>'count')::BIGINT THEN
      RAISE EXCEPTION '明細の税抜小計が商品の価格と一致しません' USING ERRCODE = '22023';
    END IF;
  END LOOP;

  -- ---- 保存 ----

  INSERT INTO orders (
    order_id, user_id, store_number, usage, order_type,
    pickup_number, price_without_tax, price_with_tax, tax_rate, payment_method
  ) VALUES (
    p_order_id, v_user_id, p_store_number, p_usage, p_order_type,
    p_pickup_number, p_price_without_tax, p_price_with_tax, v_tax_rate, p_payment_method
  )
  RETURNING to_jsonb(orders.*) INTO v_order_result;

  FOR v_detail IN SELECT * FROM jsonb_array_elements(p_order_details)
  LOOP
    v_count    := (v_detail->>'count')::INTEGER;
    v_subtotal := (v_detail->>'subtotal_without_tax')::INTEGER;
    -- 単価は商品マスタの価格を保存する（クライアントの unit_price_without_tax は読まない）。
    -- 上の照合で 小計 = 価格 × 数量 を確認済みなので、小計 ÷ 数量 がそのまま照合した価格になる。
    -- マスタを引き直さない（照合と保存の間に価格が改定されても、照合した価格と食い違わない）。
    -- 割り切れるので、orders_detail の CHECK（小計 = 単価 × 数量）も常に満たす
    v_unit_price := v_subtotal / v_count;

    INSERT INTO orders_detail (
      order_id, user_id, product_id, temperature_type_id, size_id,
      count, subtotal_without_tax, product_name, unit_price_without_tax
    ) VALUES (
      p_order_id,
      v_user_id,
      (v_detail->>'product_id')::INTEGER,
      (v_detail->>'temperature_type_id')::INTEGER,
      (v_detail->>'size_id')::INTEGER,
      v_count,
      v_subtotal,
      (SELECT p.product_name FROM products p WHERE p.product_id = (v_detail->>'product_id')::INTEGER),
      v_unit_price
    );
  END LOOP;

  RETURN jsonb_build_object('success', true, 'order', v_order_result);
END;
$function$
;

-- ----------------------------------------------------------------------------
-- 適用後の確認: ACL が保たれ、オーバーロードが 1 つのままであること
-- ----------------------------------------------------------------------------
DO $$
DECLARE
  v_sig CONSTANT regprocedure :=
    'public.create_order_with_details(varchar, varchar, smallint, smallint, varchar, integer, integer, varchar, jsonb, smallint)'::regprocedure;
BEGIN
  IF (SELECT count(*) FROM pg_proc
       WHERE pronamespace = 'public'::regnamespace AND proname = 'create_order_with_details') <> 1 THEN
    RAISE EXCEPTION 'create_order_with_details のオーバーロードが 1 つではありません';
  END IF;

  IF has_function_privilege('anon', v_sig, 'EXECUTE') THEN
    RAISE EXCEPTION 'anon が create_order_with_details を実行できます';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
     WHERE p.oid = v_sig AND a.grantee = 0 AND a.privilege_type = 'EXECUTE'
  ) THEN
    RAISE EXCEPTION 'PUBLIC が create_order_with_details を実行できます';
  END IF;

  IF NOT has_function_privilege('authenticated', v_sig, 'EXECUTE')
     OR NOT has_function_privilege('service_role', v_sig, 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated / service_role が create_order_with_details を実行できません';
  END IF;
END
$$;
