-- ============================================================================
-- Issue #1262: create_order_with_details の拒否のうち、点数超過の ERRCODE と、点数・回数の文言を変える
--
-- ###########################################################################
-- # 適用の前提（#1256 から引き継ぐ）
-- #   頻度制限が回避されないよう、本番で authenticated が orders を UPDATE できないこと
-- #   （#1214 の段階 2。20261102140000_revoke_update_on_orders_stage2.sql が適用済みであること）を確認する。
-- #     select has_table_privilege('authenticated', 'public.orders', 'UPDATE');   -- false であること
-- #   true なら、頻度制限は回避できる（点数の上限は有効）。詳細は 20261105130000 の冒頭を参照。
-- ###########################################################################
--
-- 【変更前の問題】
--   - 点数超過（全明細の count の合計が 10 点超）が、他の不正入力と同じ ERRCODE 22023 で返る。
--     このため、アプリが「点数超過」と「その他の不正入力」を区別できない。
--   - 点数超過・回数超過の文言が、利用者に見せる文としては適切でない。
--
-- 【変更内容】（引数・戻り値・SECURITY DEFINER・search_path・検査の順は変えない）
--   1. 点数超過: ERRCODE 22023 → 独自の SQLSTATE ORD01。
--      文言は「オーダーは10点まででお願いします。」
--   2. 回数超過（1 時間に 3 件まで）: ERRCODE 54000 は維持。
--      文言は「オーダーは、1時間で3回までです。」
--   他の不正入力（17 件）は 22023 のまま。
--
-- 【ORD01 を選んだ理由】
--   - 5 文字の独自コードは、PostgreSQL の標準コードと衝突しない。
--   - PostgREST は、未知の SQLSTATE を HTTP 400 で返す。
--   - 53400（configuration_limit_exceeded）は、PostgREST が HTTP 503 で返す。
--     監視で 5xx に数えられるため、使わない。
--
-- 【適用条件】
--   CREATE OR REPLACE で同じシグネチャを置き換えるので、20261105130000 が適用済みでも未適用でも通る。
--   ACL と所有者はそのまま。
--
-- 【正規の経路への影響】
--   アプリは ERRCODE と文言を見ていない（どちらの拒否も、いまは汎用のエラー表示）。
--
-- 【既存行への影響】なし（関数の置き換えのみ。データは変えない）
--
-- 【ロールバック】
--   20261105130000_limit_order_items_and_frequency.sql の create_order_with_details の本体を
--   新しいマイグレーションとして流し直す（版は本ファイルより大きくする）。
--   適用済みのマイグレーションは書き換えない。
--
-- 【適用の順】マイグレーションのみ（db push）。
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
  v_item_sum     BIGINT := 0;
  v_recent_orders INTEGER;
  c_max_items CONSTANT INTEGER := 10;
  c_max_orders_per_hour CONSTANT INTEGER := 3;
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
    v_item_sum := v_item_sum + (v_detail->>'count')::BIGINT;
  END LOOP;

  -- 注文全体の商品数（全明細の count の合計）の上限（#1256）
  IF v_item_sum > c_max_items THEN
    RAISE EXCEPTION 'オーダーは10点まででお願いします。' USING ERRCODE = 'ORD01';
  END IF;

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

  -- 頻度制限（#1256）: 同じアカウントから 1 時間に 3 件まで。
  -- 利用者ごとにロックで直列化し、ロックを取った後に数える（同時に 4 件通るのを防ぐ）
  PERFORM pg_advisory_xact_lock(hashtextextended('create_order_with_details:' || v_user_id::text, 0));

  SELECT count(*) INTO v_recent_orders
    FROM public.orders
   WHERE user_id = v_user_id
     AND created_at >= now() - interval '1 hour';

  IF v_recent_orders >= c_max_orders_per_hour THEN
    RAISE EXCEPTION 'オーダーは、1時間で3回までです。' USING ERRCODE = '54000';
  END IF;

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
