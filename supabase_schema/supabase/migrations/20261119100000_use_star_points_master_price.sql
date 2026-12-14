-- Issue #1257: スターの交換（use_star_points）で、必要スターをサーバーのマスタの値にし、失効済みのスターを使わない
--
-- 変更前の問題（20261105120000 の use_star_points）:
--   1. 必要スター（p_point_used）をクライアントが自由に指定できる。高い商品を、少ないスターで交換できる。
--      （現状は何も発行しないので実害は記録の不整合だけだが、e チケットの発行を作る前に塞ぐ必要がある）
--   2. NULL は比較が NULL になって通り、0.04 のような値は 0 より大きいので通り、numeric(10,1) への代入で 0.0 に丸められる。
--   3. expiration_flag（失効）を見ない。保有スターの表示（get_total_points_with_expiration_flag_zero）は
--      flag = false の分だけの合計なので、画面の保有スターと、交換で使える量が食い違う。
--   4. 交換商品のマスタ（star_rewards_exchange_items.points）と、アプリの固定値が食い違う（ID 1: アプリ 30、シード 25）。
--
-- このマイグレーション:
--   - use_star_points は、交換商品の必要スターを、マスタ（star_rewards_exchange_items.points）から引いて、
--     その値だけを消費する。p_point_used は、NULL・0 以下・マスタの値と違うものを、全て例外にする
--     （アプリは、利用者に見せた値を送るので、一致していれば通る。食い違いは「表示と違う量が引かれる」ことになるため拒否する）。
--     端数は、一致の検査で弾かれるので、丸めの問題は起きない。
--   - 存在しない交換商品は、例外にする。
--   - 保有スターの確認と消費は、expiration_flag = false の分だけにする（表示の合計と同じ範囲）。
--     失効の処理（フラグを立てる）は、この Issue の範囲外。期限（expiration_datetime）の経過は見ない。
--   - 交換商品 ID 1（カスタマイズ eTicket）の必要スターを、25 から 30 に直す（アプリの値を正とする。ユーザーの決定）。
--     マスタが 25 の行だけを直す（すでに別の値なら変えない）。
--   - 引数・戻り値・権限は変えない（CREATE OR REPLACE は GRANT を保つ）。アプリのコードは変えない。
--
-- アプリ・既存の行に影響しない理由:
--   - アプリは、交換商品 ID と、画面に出している必要スター（ID 2〜6 はマスタと一致。ID 1 は上で 30 に揃える）を送る。
--     一致するので、これまでどおり通る。古いアプリも同じ。
--   - 既存の star_usage・star_aggregations の行は変えない。
--
-- 適用の順: マイグレーションだけでよい（アプリの変更は無い）。
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #   (1) 交換商品のマスタ（適用後は ID 1 が 30。ID 2〜6 は 90・130・190・400・400）
-- #     select id, short_name, points from public.star_rewards_exchange_items order by id;
-- #   (2) 関数の定義に、マスタの参照と失効の除外が入っていること（true になる）
-- #     select position('star_rewards_exchange_items' in pg_get_functiondef(p.oid)) > 0 as uses_master,
-- #            position('expiration_flag' in pg_get_functiondef(p.oid)) > 0 as skips_expired
-- #       from pg_proc p
-- #      where p.oid = 'public.use_star_points(uuid, text, integer, numeric)'::regprocedure;
-- ###########################################################################
--
-- 戻し方: 20261105120000_server_side_star_grant_and_lock_down_star_writes.sql の use_star_points を、
--   CREATE OR REPLACE で入れ直す（マスタの ID 1 の値は、必要なら UPDATE で戻す）。

UPDATE public.star_rewards_exchange_items
   SET points = 30
 WHERE id = 1
   AND short_name = 'カスタマイズeTicket'
   AND points = 25;

CREATE OR REPLACE FUNCTION public.use_star_points(p_user_id uuid, p_order_id text, p_exchange_item_id integer, p_point_used numeric)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$DECLARE
  v_uid UUID;
  v_star_usage_id UUID;
  v_item_points INTEGER;
  v_remaining_points NUMERIC(10,1);
  v_record RECORD;
BEGIN
  -- 呼び出し元の確認（SECURITY DEFINER なので、p_user_id をそのまま信用しない）
  v_uid := auth.uid();
  IF v_uid IS NULL OR p_user_id IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION 'ユーザーが認証されていません' USING ERRCODE = '42501';
  END IF;

  -- 入力値の検証（NULL・0 以下は拒否する）
  IF p_point_used IS NULL OR p_point_used <= 0 THEN
    RAISE EXCEPTION 'ポイント数は0より大きい値である必要があります';
  END IF;

  -- 交換商品の必要スターは、サーバーのマスタの値。クライアントの値は、一致するときだけ受け付ける
  SELECT i.points INTO v_item_points
  FROM public.star_rewards_exchange_items i
  WHERE i.id = p_exchange_item_id;

  IF NOT FOUND OR v_item_points <= 0 THEN
    RAISE EXCEPTION '交換商品が見つかりません';
  END IF;

  IF p_point_used IS DISTINCT FROM v_item_points::numeric THEN
    RAISE EXCEPTION '必要スターが交換商品の値と一致しません（交換商品: %, 指定: %）', v_item_points, p_point_used;
  END IF;

  -- 同時の消費で二重に引き当てないよう、利用者の集計の行をロックする
  PERFORM 1
  FROM public.star_aggregations
  WHERE user_id = v_uid
  FOR UPDATE;

  -- 利用可能なポイントの合計を確認（失効済み（expiration_flag = true）の分は含めない。表示の合計と同じ範囲）
  SELECT COALESCE(SUM(total_points), 0) INTO v_remaining_points
  FROM public.star_aggregations
  WHERE user_id = v_uid AND expiration_flag = false;

  -- 利用可能なポイントが足りるか確認
  IF v_remaining_points < v_item_points THEN
    RAISE EXCEPTION '利用可能なポイントが不足しています（利用可能: %, 必要: %）', v_remaining_points, v_item_points;
  END IF;

  -- トランザクション開始
  BEGIN
    -- スター利用テーブルにレコード追加（p_order_id は無視して NULL で保存する）
    INSERT INTO public.star_usage (
      user_id,
      order_id,
      exchange_item_id,
      point_used,
      created_at,
      updated_at
    ) VALUES (
      v_uid,
      NULL,
      p_exchange_item_id,
      v_item_points,
      NOW(),
      NOW()
    )
    RETURNING id INTO v_star_usage_id;

    v_remaining_points := v_item_points;

    FOR v_record IN
      SELECT target_year_month, total_points, expiration_datetime
      FROM public.star_aggregations
      WHERE user_id = v_uid AND total_points > 0 AND expiration_flag = false
      ORDER BY expiration_datetime ASC
    LOOP
      DECLARE
        v_points_to_use NUMERIC(10,1);
      BEGIN
        v_points_to_use := LEAST(v_record.total_points, v_remaining_points);

        UPDATE public.star_aggregations
        SET
          total_points = total_points - v_points_to_use,
          updated_at = NOW()
        WHERE user_id = v_uid AND target_year_month = v_record.target_year_month;

        v_remaining_points := v_remaining_points - v_points_to_use;

        EXIT WHEN v_remaining_points <= 0;
      END;
    END LOOP;

    IF v_remaining_points > 0 THEN
      RAISE EXCEPTION 'ポイントの消費に失敗しました。残りのポイント: %', v_remaining_points;
    END IF;

    RETURN v_star_usage_id;

  EXCEPTION WHEN OTHERS THEN
    RAISE;
  END;
END;$function$
;

-- 検証: 関数の性質（SECURITY DEFINER・search_path 固定・EXECUTE 権限）が変わっていないこと、
--       マスタの参照と失効の除外が入っていること、交換商品 ID 1 が 25 のまま残っていないこと
DO $do$
DECLARE
  v_oid oid := 'public.use_star_points(uuid, text, integer, numeric)'::regprocedure;
  v_def text := pg_get_functiondef(v_oid);
BEGIN
  IF NOT (SELECT p.prosecdef FROM pg_proc p WHERE p.oid = v_oid) THEN
    RAISE EXCEPTION 'use_star_points が SECURITY DEFINER ではありません';
  END IF;

  IF NOT (SELECT coalesce(p.proconfig, ARRAY[]::text[]) @> ARRAY['search_path=public'] FROM pg_proc p WHERE p.oid = v_oid) THEN
    RAISE EXCEPTION 'use_star_points の search_path が public に固定されていません';
  END IF;

  IF has_function_privilege('anon', v_oid, 'EXECUTE') THEN
    RAISE EXCEPTION 'anon が use_star_points を実行できます';
  END IF;

  IF NOT has_function_privilege('authenticated', v_oid, 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated が use_star_points を実行できません';
  END IF;

  IF position('star_rewards_exchange_items' IN v_def) = 0 OR position('expiration_flag = false' IN v_def) = 0 THEN
    RAISE EXCEPTION 'use_star_points に、マスタの参照または失効の除外が入っていません';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.star_rewards_exchange_items i
     WHERE i.id = 1 AND i.short_name = 'カスタマイズeTicket' AND i.points = 25
  ) THEN
    RAISE EXCEPTION '交換商品 ID 1 の必要スターが 25 のままです';
  END IF;
END
$do$;
