-- ============================================================================
-- Issue #1256: create_order_with_details に、注文全体の商品数の上限と、注文の頻度制限を足す
--
-- ###########################################################################
-- # 適用の前提（必ず確認する）
-- #   頻度制限が回避されないよう、本番で authenticated が orders を UPDATE できないこと
-- #   （#1214 の段階 2。20261102140000_revoke_update_on_orders_stage2.sql が適用済みであること）を確認する。
-- #     select has_table_privilege('authenticated', 'public.orders', 'UPDATE');   -- false であること
-- #   理由: 数える対象は user_id = auth.uid() の注文。guard_orders_update は、本人による user_id の NULL 化を
-- #   許す（段階 2 の論点として残してある）。UPDATE の権限が残っていると、利用者が自分の注文の user_id を
-- #   NULL にして数を減らし、頻度制限を回避できる。UPDATE 権限を外す段階 2 は、全店舗の端末が新しいアプリに
-- #   なってから適用する、という保留がある（設計書 0011 の 6・8）。
-- #   true なら、このマイグレーションを適用しても、頻度制限は回避できる（点数の上限は有効）。
-- ###########################################################################
--
-- 【変更前の問題】
--   #1237・#1248 までの検証は、明細の数量(count)の 1 件あたりの桁数しか見ていない。
--   このため、認証済みのユーザーが、巨大な 1 注文（例: count 999999999 の明細）や、
--   注文の乱発で、スターを大量に作れた（#1249 のレビュー H1）。
--
-- 【変更内容】（引数・戻り値・SECURITY DEFINER・search_path は変えない）
--   1. 注文全体の商品数の合計（全明細の count の合計）を 10 点までにする。
--      超えたら ERRCODE 22023「注文の商品数が多すぎます（10 点まで）」。
--      金額の上限は入れない（最大額は「マスタの最高額 × 10」に収まる）。
--      検査は 1 回目のループの直後（金額の検査の前）。明細 100 件の上限の検査は残す。
--   2. 同じアカウントからの注文を、1 時間に 3 件までにする（4 件目を拒否）。
--      超えたら ERRCODE 54000「注文の回数が多すぎます。しばらくしてから、もう一度お試しください」。
--      - public.orders を user_id = auth.uid() かつ created_at >= now() - interval '1 hour' で数える
--        （窓の境界ちょうどの注文も数える）。新しいテーブルは作らない。
--      - 同時実行は、利用者ごとの pg_advisory_xact_lock で直列化し、ロックを取った後に数える
--        （READ COMMITTED では、ロック後の次の文は新しいスナップショットで数えるため）。
--        ロックの使い方は 20261026120000_add_rpc_consume_rate_limit.sql と同じ。
--      - 利用者は orders.created_at を変えられない（トリガー guard_orders_update が全ロールで変更を拒否。
--        INSERT / DELETE は anon・authenticated から外してある）ため、数を減らして回避できない。
--      - 検査の順: 入力の検証（点数を含む）→ 商品マスタとの照合 → 頻度制限 → 保存。
--        入力が不正なら、上限に達していても、頻度制限ではなく入力の検証のエラーになる。
--
-- 【正規の経路への影響】
--   - 過去に 10 点を超える注文は無い（ユーザーの申告）。
--   - 1 時間に 4 回注文する利用者は拒否される（決定による仕様）。
--   - アプリは変えない。どちらの拒否も、いまは「決済処理中にエラーが発生しました」の表示になる
--     （アプリの文言は別の PR）。
--
-- 【既存行への影響】なし（関数の置き換えのみ。データは変えない）
--
-- 【ここでは扱わないもの】
--   products.is_active、サイズと温度の組合せ、店舗の検証、スターの付与の上限、交換の仕組み、アプリの変更
--
-- 【ロールバック】
--   20261105100000_verify_order_prices_with_product_master.sql の create_order_with_details の本体を
--   新しいマイグレーションとして流し直す。引数の並びを変えていないので、ACL はそのまま残る。
--   ただし、戻すと巨大な 1 注文と注文の乱発を再び許す、脆弱な状態になる。
--   適用済みのマイグレーションは書き換えない。
--
-- 【適用の順】マイグレーションのみ（db push）。アプリの変更は不要。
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
    RAISE EXCEPTION '注文の商品数が多すぎます（10 点まで）' USING ERRCODE = '22023';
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
    RAISE EXCEPTION '注文の回数が多すぎます。しばらくしてから、もう一度お試しください' USING ERRCODE = '54000';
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
