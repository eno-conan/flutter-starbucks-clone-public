-- Issue #1355: モバイルオーダーで e チケットを使い、会計の最後に割り引く（サーバー側。設計書 0014）
--
-- 変更前の問題:
--   create_order_with_details は、金額を「明細の小計の合計 = 税抜」「税込 − 税抜 = floor(税抜 × 税率 / 100)」で検査する（#1237）。
--   割引後の金額を入れると拒否されるため、割引を表す入口が無い。交換した e チケット（STAR_REWARD。#1116 で発行）にも、
--   割引の定義が無く、注文には使えなかった。
--
-- このマイグレーション:
--   1. star_rewards_exchange_items に、割引額の列 discount_amount（税込の円。NULL は割引の対象外）を足し、
--      景品名が eTicket 300 / 500 / 800 / 1900 の 4 件に、300・500・800・1900 を入れる（定額の値引き。ユーザーの決定）。
--      「カスタマイズ」（ID 1）とグッズ（ID 6）は NULL のまま（今回は対象外。ユーザーの決定）。
--   2. orders に、使った e チケットの ID（user_ticket_id）と、割引額（e_ticket_discount_amount。税込）を足す（どちらも NULL 可）。
--      user_ticket_id に外部キーは張らない（期限切れのチケットは cleanup_expired_user_tickets が消すため。履歴として残す値）。
--   3. create_order_with_details に、引数 p_user_ticket_id（省略可。NULL ならこれまでと同じ検査・動作）を足す。
--      指定されたときは、サーバーが次を行う。クライアントの金額は、照合にだけ使い、割引額は読まない。
--        - e チケットが、本人のもので、未使用で、期限内で、割引の定義があること（FOR UPDATE でロック）。違えば 22023
--        - 割引前の税込 T0 = A + floor(A × 税率 / 100)（A は明細の小計の合計。明細は #1248 の検査でマスタ価格と一致済み）
--        - 割引額 D = min(定義の額, T0)（0 円まで）。割引後の税込 T = T0 − D。税抜 = floor(T × 100 / (100 + 税率))
--        - 渡された税込・税抜が、T・税抜と一致すること。違えば 22023
--        - orders の保存と同じトランザクションで、user_tickets.is_used = true・used_at = now()（注文が失敗すれば、使用済みにならない）
--      スターの付与は、orders.price_with_tax（割引後の税込）から計算する（ユーザーの決定。#1249 の式は変えない）。
--   4. 引数が増えるため、旧い 10 引数の関数は DROP して、11 引数で作り直す（オーバーロードを残すと、
--      PostgREST が曖昧な呼び出しで失敗しうる）。権限は、PUBLIC・anon から取り消し、authenticated・service_role に付ける。
--
-- アプリ・既存の注文に影響しない理由:
--   - アプリの呼び出しは、名前つきの引数（PostgREST）で、p_user_ticket_id を送らない。省略時は NULL で、これまでと同じ検査・動作。
--   - 既存の orders の行は変えない（新しい列は NULL）。
--
-- 適用の順: マイグレーションが先、アプリは後（割引のモーダルと注文への受け渡しは、別の PR）。
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #   (1) 割引の定義（適用後は ID 2〜5 が 300・500・800・1900。ID 1・6 は NULL）
-- #     select id, short_name, points, discount_amount from public.star_rewards_exchange_items order by id;
-- #   (2) 関数が 1 つだけで、引数に p_user_ticket_id があること
-- #     select p.oid::regprocedure, pg_get_function_arguments(p.oid)
-- #       from pg_proc p
-- #      where p.pronamespace = 'public'::regnamespace and p.proname = 'create_order_with_details';
-- #   (3) 権限（anon は false、authenticated は true）
-- #     select has_function_privilege('anon', p.oid, 'EXECUTE') as anon_can,
-- #            has_function_privilege('authenticated', p.oid, 'EXECUTE') as authenticated_can
-- #       from pg_proc p
-- #      where p.pronamespace = 'public'::regnamespace and p.proname = 'create_order_with_details';
-- ###########################################################################
--
-- 戻し方: 新しいマイグレーションで、11 引数の関数を DROP し、20261106100000_reword_order_limit_errors.sql の定義を入れ直す
--   （適用済みのマイグレーションは書き換えない。追加した列は、残してよい）。

-- 1. 景品マスタの割引額
ALTER TABLE public.star_rewards_exchange_items
  ADD COLUMN IF NOT EXISTS discount_amount integer;

ALTER TABLE public.star_rewards_exchange_items
  DROP CONSTRAINT IF EXISTS star_rewards_exchange_items_discount_amount_positive;
ALTER TABLE public.star_rewards_exchange_items
  ADD CONSTRAINT star_rewards_exchange_items_discount_amount_positive
  CHECK (discount_amount IS NULL OR discount_amount > 0);

COMMENT ON COLUMN public.star_rewards_exchange_items.discount_amount IS '割引額';

UPDATE public.star_rewards_exchange_items
   SET discount_amount = CASE
         WHEN short_name LIKE '%eTicket300'  THEN 300
         WHEN short_name LIKE '%eTicket500'  THEN 500
         WHEN short_name LIKE '%eTicket800'  THEN 800
         WHEN short_name LIKE '%eTicket1900' THEN 1900
       END
 WHERE discount_amount IS NULL
   AND (short_name LIKE '%eTicket300' OR short_name LIKE '%eTicket500'
        OR short_name LIKE '%eTicket800' OR short_name LIKE '%eTicket1900');

-- 2. 注文に、使った e チケットと割引額
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS user_ticket_id integer,
  ADD COLUMN IF NOT EXISTS e_ticket_discount_amount integer;

ALTER TABLE public.orders
  DROP CONSTRAINT IF EXISTS orders_e_ticket_discount_amount_non_negative;
ALTER TABLE public.orders
  ADD CONSTRAINT orders_e_ticket_discount_amount_non_negative
  CHECK (e_ticket_discount_amount IS NULL OR e_ticket_discount_amount >= 0);

COMMENT ON COLUMN public.orders.user_ticket_id IS '使用したeチケットID';
COMMENT ON COLUMN public.orders.e_ticket_discount_amount IS 'eチケット割引額';

-- 3. create_order_with_details（10 引数を、11 引数に置き換える）
DROP FUNCTION IF EXISTS public.create_order_with_details(
  character varying, character varying, smallint, smallint, character varying,
  integer, integer, character varying, jsonb, smallint
);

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
  p_tax_rate smallint DEFAULT NULL,
  p_user_ticket_id integer DEFAULT NULL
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
  v_ticket       RECORD;
  v_discount_def INTEGER;
  v_gross_with_tax BIGINT;
  v_discount     BIGINT;
  v_final_with_tax BIGINT;
  v_final_without_tax BIGINT;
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
  IF p_user_ticket_id IS NULL THEN
    IF p_price_without_tax IS NULL OR p_price_without_tax <= 0 THEN
      RAISE EXCEPTION '税抜金額は 0 より大きい値で指定してください' USING ERRCODE = '22023';
    END IF;

    IF v_subtotal_sum <> p_price_without_tax THEN
      RAISE EXCEPTION '明細の税抜小計の合計と税抜金額が一致しません' USING ERRCODE = '22023';
    END IF;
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
  IF p_user_ticket_id IS NULL THEN
    IF p_price_with_tax IS NULL
       OR (p_price_with_tax::BIGINT - p_price_without_tax::BIGINT)
          <> floor(p_price_without_tax::NUMERIC * v_tax_rate / 100.0) THEN
      RAISE EXCEPTION '税込金額が税抜金額と税率から計算した値と一致しません' USING ERRCODE = '22023';
    END IF;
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
  -- e チケットの割引（#1355）。割引額はサーバーが e チケットの定義から計算し、クライアントの金額は照合だけに使う
  IF p_user_ticket_id IS NOT NULL THEN
    -- 本人のチケットだけを、行ロックつきで取得する（同じチケットの同時の利用を直列にする）
    SELECT ut.ticket_type, ut.definition_id, ut.expired_at, ut.is_used
      INTO v_ticket
      FROM public.user_tickets ut
     WHERE ut.id = p_user_ticket_id
       AND ut.user_id = v_user_id
     FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'e チケットが見つかりません' USING ERRCODE = '22023';
    END IF;

    IF v_ticket.is_used THEN
      RAISE EXCEPTION 'この e チケットは使用済みです' USING ERRCODE = '22023';
    END IF;

    IF v_ticket.expired_at <= now() THEN
      RAISE EXCEPTION 'この e チケットは有効期限が切れています' USING ERRCODE = '22023';
    END IF;

    IF v_ticket.ticket_type IS DISTINCT FROM 'STAR_REWARD' THEN
      RAISE EXCEPTION 'この e チケットはモバイルオーダーで使えません' USING ERRCODE = '22023';
    END IF;

    SELECT sri.discount_amount INTO v_discount_def
      FROM public.star_rewards_exchange_items sri
     WHERE sri.id = v_ticket.definition_id;

    IF v_discount_def IS NULL THEN
      RAISE EXCEPTION 'この e チケットはモバイルオーダーで使えません' USING ERRCODE = '22023';
    END IF;

    -- 割引前の税込 = 税抜の合計 + floor(税抜の合計 × 税率 / 100)。割引額は、割引前の税込を上限にする（0 円まで）
    v_gross_with_tax := v_subtotal_sum + floor(v_subtotal_sum::NUMERIC * v_tax_rate / 100.0)::BIGINT;
    v_discount := least(v_discount_def::BIGINT, v_gross_with_tax);
    v_final_with_tax := v_gross_with_tax - v_discount;
    -- 税込の合計を正にして、税抜はそこから逆算する（値引き扱い。割引額は税率によらず同額）
    v_final_without_tax := floor(v_final_with_tax::NUMERIC * 100.0 / (100 + v_tax_rate))::BIGINT;

    IF p_price_with_tax IS NULL OR p_price_with_tax::BIGINT <> v_final_with_tax THEN
      RAISE EXCEPTION '税込金額が e チケットの割引後の金額と一致しません' USING ERRCODE = '22023';
    END IF;

    IF p_price_without_tax IS NULL OR p_price_without_tax::BIGINT <> v_final_without_tax THEN
      RAISE EXCEPTION '税抜金額が e チケットの割引後の金額と一致しません' USING ERRCODE = '22023';
    END IF;
  END IF;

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
    pickup_number, price_without_tax, price_with_tax, tax_rate, payment_method,
    user_ticket_id, e_ticket_discount_amount
  ) VALUES (
    p_order_id, v_user_id, p_store_number, p_usage, p_order_type,
    p_pickup_number, p_price_without_tax, p_price_with_tax, v_tax_rate, p_payment_method,
    p_user_ticket_id, CASE WHEN p_user_ticket_id IS NULL THEN NULL ELSE v_discount::INTEGER END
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

  -- 使用済みにする（注文の保存と同じトランザクション。注文が失敗すれば、チケットも使用済みにならない）
  IF p_user_ticket_id IS NOT NULL THEN
    UPDATE public.user_tickets
       SET is_used = true,
           used_at = now()
     WHERE id = p_user_ticket_id
       AND user_id = v_user_id;
  END IF;

  RETURN jsonb_build_object('success', true, 'order', v_order_result);
END;
$function$
;

REVOKE ALL ON FUNCTION public.create_order_with_details(
  character varying, character varying, smallint, smallint, character varying,
  integer, integer, character varying, jsonb, smallint, integer
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.create_order_with_details(
  character varying, character varying, smallint, smallint, character varying,
  integer, integer, character varying, jsonb, smallint, integer
) TO authenticated, service_role;

-- 検証: 関数が 1 つだけで、権限が正しく、割引の定義が入っていること
DO $do$
DECLARE
  v_sig CONSTANT regprocedure :=
    'public.create_order_with_details(varchar, varchar, smallint, smallint, varchar, integer, integer, varchar, jsonb, smallint, integer)'::regprocedure;
BEGIN
  IF (SELECT count(*) FROM pg_proc
       WHERE pronamespace = 'public'::regnamespace AND proname = 'create_order_with_details') <> 1 THEN
    RAISE EXCEPTION 'create_order_with_details のオーバーロードが 1 つではありません';
  END IF;

  IF NOT (SELECT p.prosecdef FROM pg_proc p WHERE p.oid = v_sig) THEN
    RAISE EXCEPTION 'create_order_with_details が SECURITY DEFINER ではありません';
  END IF;

  IF NOT (SELECT coalesce(p.proconfig, ARRAY[]::text[]) @> ARRAY['search_path=public'] FROM pg_proc p WHERE p.oid = v_sig) THEN
    RAISE EXCEPTION 'create_order_with_details の search_path が public に固定されていません';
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

  IF EXISTS (
    SELECT 1 FROM public.star_rewards_exchange_items
     WHERE discount_amount IS NOT NULL AND discount_amount NOT IN (300, 500, 800, 1900)
  ) THEN
    RAISE EXCEPTION 'star_rewards_exchange_items.discount_amount に想定外の値があります';
  END IF;
END
$do$;
