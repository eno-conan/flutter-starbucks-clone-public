-- ============================================================================
-- Issue #1214 段階 B: create_order_with_details に入力の検証を追加する
--
-- 【変更前の問題】
--   create_order_with_details は SECURITY DEFINER で、クライアントが送る金額・支払方法・
--   受取番号・明細をそのまま信用して orders / orders_detail に書いていた。
--   段階 A（20261102150000_lock_down_orders_writes.sql）で REST の直接 INSERT を閉じたため、
--   この RPC が注文を作る唯一の入口になっている。そこで、認証済みのユーザーでも作れてはならない
--   注文（税抜金額 0 以下、明細の合計と合わない金額、税率と合わない税額、
--   'クレジットカード' 以外の支払方法、受取番号なし、明細なし）を、RPC の本体で拒否する。
--
-- 【追加する検証】（auth.uid() の確認の直後。違反は ERRCODE 22023 の例外）
--   - p_order_details が jsonb の配列で 1 件以上 100 件以下（小計 0 の明細を無制限に並べて
--     orders_detail を肥大させるのを防ぐ）。各要素が JSON オブジェクトで、
--     count（正の整数）と subtotal_without_tax（0 以上の整数）を JSON の数値で持つ
--     （型変換の失敗で「invalid input syntax」のような不明瞭なエラーにならないよう、先に検査する）
--   - p_price_without_tax > 0
--   - 明細の subtotal_without_tax の合計 = p_price_without_tax
--   - p_usage が 1 なら税率 10、2・3 なら 8（それ以外は拒否）。
--     p_tax_rate が NULL でなければ、この税率と一致すること
--   - p_price_with_tax - p_price_without_tax = floor(p_price_without_tax * 税率 / 100.0)
--     （p_tax_rate が NULL のときも同じ期待税率で検査する。orders.tax_rate には期待税率を保存する）
--   - p_payment_method は 'クレジットカード' のみ
--   - p_pickup_number は NULL でなく、前後の空白を除いて空でない
--
-- 【ここでは検査しないもの】
--   - DB の CHECK / 外部キーが既に守るもの: usage ∈ {1,2,3}、order_type ∈ {1,2}、tax_rate 0..100、
--     count > 0、store_number の存在、price_with_tax >= price_without_tax
--   - 単価と商品マスタ（product_sizes.price）の突き合わせ（カートの小計がクライアントの値のため、
--     古い単価の正規の注文を拒否する。別 Issue）
--   - 営業時間（別 Issue）
--
-- 【根拠】
--   本番の過去の注文 67 件に対する事前検査（supabase_schema/supabase/snippets/preflight_step4.sql）で、
--   上のすべてのルールの違反が 0 件だった。したがって、正規の過去の注文は拒否されない。
--
-- 【適用後の影響】
--   - アプリの正規の経路（クレジットカード固定、税率は usage から決まる、税額は切り捨て、
--     小計の合計 = 税抜金額）は影響を受けない。
--   - 上のルールに合わない呼び出しは、ERRCODE 22023 と日本語のメッセージで失敗する。
--     例外は関数全体のトランザクションを巻き戻すため、orders / orders_detail に行は残らない。
--   - 明細が 101 件以上の呼び出しは拒否される。アプリのカートの明細は 100 件に届かない想定。
--   - 引数の並びと型は変えない（オーバーロードを増やさない）。CREATE OR REPLACE は ACL を保つので
--     GRANT / REVOKE は再実行しない。末尾の DO ブロックで ACL とオーバーロードの数を確かめる。
--   - 既存の pgTAP orders_write_lockdown.test.sql は支払方法 'test' で RPC を呼んでいたため、
--     同じ変更で 'クレジットカード' に直した。
--
-- 【ロールバック】
--   20260820100003_step3_user_deletion_policy.sql の create_order_with_details の本体
--   （CREATE OR REPLACE FUNCTION public.create_order_with_details ... の定義）を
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
    v_unit_price := COALESCE((v_detail->>'unit_price_without_tax')::INTEGER, v_subtotal / v_count);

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
