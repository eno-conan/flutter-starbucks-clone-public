-- Issue #1261: スターの付与に、利用者ごとの 1 日あたりの上限（100 star。日本時間の 1 日）を入れる
--
-- 変更前の問題:
--   #1249 で、付与はサーバーが注文の税込金額から計算する（60 円で 1 star）ようになり、#1256 で、1 注文は合計 10 点まで・
--   同じ利用者は 1 時間に 3 注文までになった。ただし、付与そのものの上限は無い。
--   見積もり（シードの最高額 580 円。本番の最高額は未確認）では、1 アカウントで約 7,650 star/日になり、
--   交換の最大（400 点。シードの値）を数時間ごとに作れる。アカウントを増やすと線形に増えるため、
--   付与の上限は、複数アカウントへの本命の対策でもある。
--
-- このマイグレーション（handle_star_acquisition だけを変える。テーブル・ポリシー・権限は変えない）:
--   - 利用者ごとに、日本時間の 1 日（0 時〜24 時）の付与の合計を 100 star までにする。
--     上限の値（100）は、プロダクトの担当者の判断（Issue のコメントで確認。通常の利用は 1 日に数回の注文で、
--     交換の最大 400 点には 4 日かかる）。値を変えるときは、この関数の v_daily_cap と設計書 0007 を直す。
--   - 超える注文は、上限までの残りだけを付与する（途中まで付与）。残りが 0 のときは、0 star で行を記録する
--     （star_acquisitions.acquired_points は 0 以上を許す）。これで、同じ注文の再呼び出しが、あとから付与を増やさない
--     （(order_id, category) は一意）。戻り値は、これまでどおり success（アプリの呼び出しは変えない）。
--   - 同じ利用者の同時の呼び出しで上限を超えないよう、利用者ごとのアドバイザリロック（トランザクション内）で直列にする。
--   - 1 日の境界は日本時間。月次集計（star_aggregations.target_year_month）は、これまでどおり UTC のまま。
--
-- アプリ・既存の注文に影響しない理由:
--   - 引数・戻り値の形・権限は変えない（CREATE OR REPLACE は GRANT を保つ）。アプリのコードは変えない。
--   - 通常の利用（1 日の付与が 100 star 未満）では、これまでと同じ値が付与される。
--   - 既存の行・集計は書き換えない。
--
-- 適用の順: マイグレーションだけでよい（アプリの変更は無い）。古いアプリも同じ RPC を呼ぶので、そのまま動く。
--
-- 本番の適用後の確認（読み取りだけ）:
--   select pg_get_functiondef('public.handle_star_acquisition(uuid, character varying, smallint, numeric)'::regprocedure);
--   → v_daily_cap := 100 を含む。
--
-- 戻し方: 20261105120000_server_side_star_grant_and_lock_down_star_writes.sql の同名の関数の定義を、CREATE OR REPLACE で入れ直す。

CREATE OR REPLACE FUNCTION public.handle_star_acquisition(
  p_user_id uuid,
  p_order_id character varying,
  p_category smallint DEFAULT 2,
  p_acquired_points numeric DEFAULT NULL
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_daily_cap         constant numeric := 100;  -- 利用者ごとの 1 日（日本時間）の付与の上限（star）。#1261
    v_uid               uuid;
    v_price_with_tax    integer;
    v_points            numeric(10,1);
    v_today_start       timestamptz;
    v_today_granted     numeric;
    v_inserted          integer;
    v_target_year_month char(6);
begin
    v_uid := auth.uid();

    if v_uid is null then
        return jsonb_build_object('status', 'error', 'message', 'ユーザーが認証されていません');
    end if;

    if p_user_id is distinct from v_uid then
        return jsonb_build_object('status', 'error', 'message', 'ユーザーが一致しません');
    end if;

    if p_category is distinct from 2 then
        return jsonb_build_object('status', 'error', 'message', '付与の区分が正しくありません');
    end if;

    select o.price_with_tax
      into v_price_with_tax
      from public.orders o
     where o.order_id = p_order_id
       and o.user_id = v_uid
       and o.created_at >= now() - interval '24 hours';

    if not found then
        return jsonb_build_object('status', 'error', 'message', '対象の注文が見つかりません');
    end if;

    v_points := trunc(v_price_with_tax / 60.0, 1);

    -- 同じ利用者の同時の呼び出しを直列にして、上限を超えないようにする（トランザクションの終わりで解放）
    perform pg_advisory_xact_lock(hashtextextended('handle_star_acquisition:' || v_uid::text, 0));

    -- 日本時間の今日の 0 時（timestamptz）。今日すでに付与した合計を、上限から引く
    v_today_start := date_trunc('day', now() at time zone 'Asia/Tokyo') at time zone 'Asia/Tokyo';

    select coalesce(sum(sa.acquired_points), 0)
      into v_today_granted
      from public.star_acquisitions sa
     where sa.user_id = v_uid
       and sa.created_at >= v_today_start;

    v_points := greatest(0, least(v_points, v_daily_cap - v_today_granted));

    insert into public.star_acquisitions (user_id, order_id, category, acquired_points)
    values (v_uid, p_order_id, 2, v_points)
    on conflict (order_id, category) do nothing;

    get diagnostics v_inserted = row_count;

    if v_inserted > 0 and v_points > 0 then
        v_target_year_month := to_char(now(), 'YYYYMM');

        insert into public.star_aggregations (user_id, target_year_month, total_points)
        values (v_uid, v_target_year_month, v_points)
        on conflict (user_id, target_year_month)
        do update set total_points = star_aggregations.total_points + excluded.total_points,
                      updated_at = now();
    end if;

    return jsonb_build_object('status', 'success', 'message', '');

exception
    when others then
        raise warning 'handle_star_acquisition failed: SQLSTATE %', sqlstate;
        return jsonb_build_object('status', 'error', 'message', 'スターの付与に失敗しました');
end;
$function$
;

-- 検証: 関数が SECURITY DEFINER・search_path 固定のままで、authenticated だけが実行でき、上限の値が入っていること
DO $do$
DECLARE
  v_oid oid := 'public.handle_star_acquisition(uuid, character varying, smallint, numeric)'::regprocedure;
BEGIN
  IF NOT (SELECT p.prosecdef FROM pg_proc p WHERE p.oid = v_oid) THEN
    RAISE EXCEPTION 'handle_star_acquisition が SECURITY DEFINER ではありません';
  END IF;

  IF NOT (SELECT coalesce(p.proconfig, ARRAY[]::text[]) @> ARRAY['search_path=public'] FROM pg_proc p WHERE p.oid = v_oid) THEN
    RAISE EXCEPTION 'handle_star_acquisition の search_path が public に固定されていません';
  END IF;

  IF has_function_privilege('anon', v_oid, 'EXECUTE') THEN
    RAISE EXCEPTION 'anon が handle_star_acquisition を実行できます';
  END IF;

  IF NOT has_function_privilege('authenticated', v_oid, 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated が handle_star_acquisition を実行できません';
  END IF;

  IF position('v_daily_cap         constant numeric := 100' IN pg_get_functiondef(v_oid)) = 0 THEN
    RAISE EXCEPTION 'handle_star_acquisition に 1 日の上限（100）が入っていません';
  END IF;
END
$do$;
