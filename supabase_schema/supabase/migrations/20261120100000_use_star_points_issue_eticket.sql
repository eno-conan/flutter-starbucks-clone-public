-- Issue #1116: スターの交換（use_star_points）で、交換した商品の e チケット（user_tickets）を発行する
--
-- 変更前の問題:
--   交換の確認ダイアログには「戻すことはできません」とあるが、use_star_points はスターを消費して star_usage に
--   記録するだけで、e チケット（user_tickets）を作らなかった。利用者は、スターを失うだけで、何も受け取れなかった。
--   （必要スターのマスタ化・失効済みスターの除外は、#1257（20261119100000）で済み。この発行は、それを塞いだあとに作る前提だった）
--
-- このマイグレーション（use_star_points だけを変える。テーブル・ポリシー・権限は変えない）:
--   - 交換と同じトランザクションで、user_tickets に 1 行を発行する。
--       ticket_type   = 'STAR_REWARD'
--       definition_id = 交換商品の ID（star_rewards_exchange_items.id）
--       expired_at    = 交換の時刻 + 90 日（v_ticket_valid_days。ユーザーの決定。値を変えるときは、この関数と設計書 0007 を直す）
--     交換に失敗（スター不足・拒否）すれば、全体がロールバックされ、チケットも発行されない。
--   - 全ての交換商品で発行する（オリジナルグッズ（ID 6）も。ユーザーの決定）。割引の対象は、設計書 0014 のとおり、グッズ以外の 5 種。
--   - user_tickets は、書き込み権限を閉じている（#1282）。この関数は SECURITY DEFINER（所有者の権限）で書くので、影響しない。
--   - 引数・戻り値・権限は変えない（CREATE OR REPLACE は GRANT を保つ）。アプリのコードは変えない。
--
-- アプリ・既存の行に影響しない理由:
--   - 一覧は、すでに STAR_REWARD の行を、マスタの名前・画像つきで返す（20260130170512）ため、発行された行はそのまま表示される。
--   - 既存の star_usage・user_tickets・star_aggregations の行は変えない。過去の交換（チケット無し）は、そのまま。
--
-- 適用の順: マイグレーションだけでよい（アプリの変更は無い）。
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #   (1) 関数の定義に、チケットの発行が入っていること（true になる）
-- #     select position('user_tickets' in pg_get_functiondef(p.oid)) > 0 as issues_ticket
-- #       from pg_proc p
-- #      where p.oid = 'public.use_star_points(uuid, text, integer, numeric)'::regprocedure;
-- #   (2) 適用後に、実際に交換したあとの確認（STAR_REWARD のチケットが増える。期限は交換から 90 日）
-- #     select id, user_id, definition_id, expired_at, is_used, created_at
-- #       from public.user_tickets
-- #      where ticket_type = 'STAR_REWARD'
-- #      order by id desc limit 5;
-- ###########################################################################
--
-- 戻し方: 20261119100000_use_star_points_master_price.sql の use_star_points を、CREATE OR REPLACE で入れ直す
--   （発行済みのチケットは、残る。必要なら、手で整理する）。

CREATE OR REPLACE FUNCTION public.use_star_points(p_user_id uuid, p_order_id text, p_exchange_item_id integer, p_point_used numeric)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$DECLARE
  v_uid UUID;
  v_star_usage_id UUID;
  v_item_points INTEGER;
  v_ticket_valid_days CONSTANT INTEGER := 90;  -- 交換で発行する e チケットの有効日数（#1116）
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

    -- 交換した商品の e チケットを、同じトランザクションで発行する（definition_id は交換商品の ID。
    -- 一覧の RPC（get_user_available_tickets）が、STAR_REWARD の名前・画像をマスタから引く）
    INSERT INTO public.user_tickets (user_id, ticket_type, definition_id, expired_at)
    VALUES (v_uid, 'STAR_REWARD', p_exchange_item_id, NOW() + make_interval(days => v_ticket_valid_days));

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
--       マスタの参照・失効の除外（#1257）が残り、チケットの発行が入っていること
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
    RAISE EXCEPTION 'use_star_points に、マスタの参照または失効の除外（#1257）が入っていません';
  END IF;

  IF position('INSERT INTO public.user_tickets' IN v_def) = 0 THEN
    RAISE EXCEPTION 'use_star_points に、e チケットの発行が入っていません';
  END IF;
END
$do$;
