-- Issue #1249: スターの付与をサーバーで計算し、star_* テーブルの直接の書き込みを閉じる
--
-- ###########################################################################
-- # 適用の前提（必ず確認する）
-- #   (1) 旧アプリが POST / PATCH / DELETE /rest/v1/star_acquisitions・star_aggregations・star_usage を
-- #       直接呼んでいないこと。本番の API ログ（Dashboard の Logs -> API Edge Logs）で、
-- #       /rest/v1/star_* への POST・PATCH・DELETE が無いことを確認する。
-- #       直接書き込んでいた旧アプリは、このマイグレーションのあと 42501
-- #       （permission denied for table star_...）で失敗するようになる。
-- #       API ログの保持期間は短い（数日〜）ので、ログに無くても、まれにしか起動しない旧版が残っている可能性がある。
-- #   (2) db push は、未適用のマイグレーションを全部まとめて適用する。
-- #       先に `npx supabase db push --linked --dry-run` で、適用の対象を確認する。
-- #   (3) 適用の順は、先にこのマイグレーション、後にアプリのリリース。
-- #       新しいアプリ（p_acquired_points を送らない）を先に出すと、古い DB の関数には引数の DEFAULT が無く、
-- #       付与の呼び出しが PGRST202 で失敗し、スターが付かない（画面は壊れないが、付与されない）。
-- #   (4) 適用前の 24 時間以内に作られた注文は、このマイグレーションのあとも付与の対象になる。
-- #       #1248（20261105100000）より前に作られた注文の price_with_tax は、サーバーで検証されていない
-- #       （price_with_tax >= price_without_tax の CHECK だけ）。適用の前に、読み取りで確認する。
-- #         select order_id, user_id, price_without_tax, price_with_tax, created_at
-- #           from public.orders
-- #          where created_at >= now() - interval '24 hours'
-- #          order by price_with_tax desc
-- #          limit 20;
-- #       異常に大きい金額の注文があれば、適用の後に削除または無効化するか、
-- #       #1248 の適用から 24 時間以上あけてから、このマイグレーションを適用する。
-- ###########################################################################
--
-- 変更前の問題:
--   handle_star_acquisition（20260820100003_step3_user_deletion_policy.sql）は SECURITY INVOKER で、
--   クライアントが渡す p_user_id・p_category・p_acquired_points をそのまま star_acquisitions と
--   star_aggregations に書く。注文の金額も、注文が本人のものかも、検証しない。
--   さらに、3 テーブル（star_acquisitions・star_aggregations・star_usage）には、作成時に anon / authenticated へ
--   DELETE・INSERT・REFERENCES・SELECT・TRIGGER・TRUNCATE・UPDATE の権限が付いたままで、
--   star_acquisitions・star_aggregations の RLS ポリシーは FOR ALL（TO public・USING のみ。
--   WITH CHECK が無いので USING が WITH CHECK にも使われる）。star_usage には INSERT のポリシー
--   （20261011120000 で本人の行に限定）がある。
--   そのため、ログイン済みの利用者が、REST（/rest/v1/star_aggregations 等）や RPC で、
--   自分のスターの残高を自由に増やせた（p_acquired_points に大きな値を渡す、集計の行を直接 UPDATE する）。
--   use_star_points（20250421103953_update_rpc_use_star_points.sql）も SECURITY INVOKER で、
--   p_user_id を検証せず、p_order_id（任意の文字列）をそのまま保存する。
--
-- このマイグレーション（案 A: 引数の並び・名前・型は変えず、本体をサーバー側の計算に作り直す）:
--   1. handle_star_acquisition: SECURITY DEFINER にする。
--      - クライアントが送る p_acquired_points は無視し、注文の金額（orders.price_with_tax）から計算する。
--        レート: 税込 60 円で 1 star。付与ポイント = trunc(price_with_tax / 60.0, 1)（列が numeric(10,1) なので第 1 位で切り捨て）。
--      - p_category は 2 だけを受け付ける。
--      - 注文は order_id = p_order_id かつ user_id = auth.uid() かつ作成から 24 時間以内のものだけ。無ければ拒否。
--      - p_user_id が auth.uid() と違う、または未ログインなら拒否。
--      - (order_id, category) の重複は ON CONFLICT DO NOTHING。挿入できたときだけ、今月の集計に加算する
--        （二重の呼び出しは、集計を足さずに success を返す）。
--      - 戻り値は従来どおり jsonb {status, message}。例外は投げず、sqlerrm も返さない（固定の文言）。
--      - 末尾 2 つの引数（p_category・p_acquired_points）に DEFAULT を付ける。新しいアプリは
--        p_user_id と p_order_id だけを送ればよい。
--   2. use_star_points: SECURITY DEFINER にする。p_user_id が auth.uid() と違う、または未ログインなら
--      42501 で拒否。p_order_id は無視し、NULL で star_usage に保存する（古いアプリが 'order_id' を送っても成功する）。
--      合計を取る前に、利用者の star_aggregations の行を FOR UPDATE でロックする（同時の消費による二重引き当て防止）。
--      期限の近い順の消費・不足時の例外・p_point_used <= 0 の例外・戻り値（uuid）は変えない。
--   3. star_acquisitions・star_aggregations の FOR ALL ポリシーを外し、本人の行だけの SELECT に置き換える。
--      star_usage の INSERT のポリシーを外す（SELECT のポリシーは残す）。
--   4. 3 テーブル: INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES を PUBLIC・anon・authenticated から外す
--      （SELECT は外さない。アプリが自分の残高・履歴を読む）。
--      star_acquisitions_archive・star_usage_archive: すべての権限を PUBLIC・anon・authenticated から外す
--      （service_role の SELECT・INSERT は残る。orders のアーカイブ表と同じ扱い）。
--   5. 2 つの関数の EXECUTE を PUBLIC・anon から外し、authenticated・service_role に付ける。
--   6. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--
-- アプリの正規経路への影響: なし（適用の前提を満たしている場合）。
--   アプリは注文の完了時に RPC handle_star_acquisition を、スターの交換時に RPC use_star_points を呼ぶ。
--   古いアプリは、引数を従来どおり 4 つ（p_acquired_points つき）送るが、値は無視され、サーバーの計算に置き換わる。
--   結果（status）は見ないので、拒否されても画面は変わらない。use_star_points は、古いアプリの p_order_id が
--   無視されるので、従来どおり成功する。どちらも SECURITY DEFINER になるので、テーブルの権限の撤去の影響を受けない。
--   アーカイブ（archive_old_orders・archive_old_star_usage。SECURITY DEFINER）、auth.users 削除による user_id の
--   ON DELETE SET NULL、service_role は影響を受けない。
--   アーカイブ 2 表への権限を外しても、書き込みは上の SECURITY DEFINER の関数（所有者の権限）で動く。
--
-- 既存行への影響: なし（関数・ポリシー・権限の変更のみ。データは変えない）。
--   これまでの水増し（不正に増やされた残高）は、このマイグレーションでは直さない。
--
-- 範囲外: 交換商品の必要スターをサーバーのマスタ値にすること、e チケットの発行、expiration_flag を見ること、
--   年月の日本時間化（今月の年月は従来どおり UTC の now()）、アプリ側の await 漏れ。
-- 残るリスク（独立レビューの指摘。別 Issue で扱う）:
--   注文の金額・数量に上限が無い（create_order_with_details は count と小計を 9 桁までの整数として受ける）。
--   マスタ価格 × 大きな数量で、金額が int の範囲（約 20 億円）の注文を 1 回作ると、付与が非常に大きくなる
--   （約 3,300 万 star。numeric(10,1) の上限の約 1 億には収まる）。頻度制限だけでは塞げない。
--   金額・数量の上限（と、必要なら 1 回あたりの付与の上限）を別に入れるまで、スターの水増しは完全には防げない。
--   use_star_points の p_point_used の端数（0.04 など）は、numeric(10,1) への代入で 0.0 に丸められる。
--
-- 戻し方: 新しいマイグレーションで、次を実行する。
--   **この戻し方は、スターの残高を利用者が自由に増やせる脆弱な状態へ戻る。戻す前に、理由を Issue に残す。**
--   - 関数は、20260820100003_step3_user_deletion_policy.sql（handle_star_acquisition）と
--     20250421103953_update_rpc_use_star_points.sql（use_star_points）の定義で CREATE OR REPLACE し直す
--     （DEFAULT を外す場合は、先に DROP FUNCTION が必要）。
--   - DROP POLICY IF EXISTS "Users can view only their own star acquisitions" ON public.star_acquisitions;
--     CREATE POLICY "Users can view only their own star acquisitions" ON public.star_acquisitions
--       AS permissive FOR ALL TO public USING (((select auth.uid()) = user_id));
--     （star_aggregations も同様に "Users can view only their own star aggregations"）
--   - CREATE POLICY "ユーザーは自分のスター利用履歴のみ作成可能" ON public.star_usage
--       AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (((SELECT auth.uid()) = user_id));
--   - GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
--       ON TABLE public.star_acquisitions, public.star_aggregations, public.star_usage TO anon, authenticated;
--   - GRANT EXECUTE ON FUNCTION public.handle_star_acquisition(uuid, character varying, smallint, numeric) TO PUBLIC, anon;
--     GRANT EXECUTE ON FUNCTION public.use_star_points(uuid, text, integer, numeric) TO PUBLIC, anon;
--   アーカイブ 2 表の権限は、戻す必要が無い（アプリは使わない）。
-- 再実行: CREATE OR REPLACE・DROP POLICY IF EXISTS・REVOKE・GRANT は冪等。COMMENT ON TABLE は変えない
--   （定義書の自動生成に影響するため）。

-- ---------------------------------------------------------------------------
-- 1. handle_star_acquisition
--    引数の並び・名前・型は変えない。末尾 2 つに DEFAULT を付ける（追加は CREATE OR REPLACE で可能）
-- ---------------------------------------------------------------------------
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
    v_uid               uuid;
    v_price_with_tax    integer;
    v_points            numeric(10,1);
    v_inserted          integer;
    v_target_year_month char(6);
begin
    -- p_acquired_points は無視する（クライアントの値は信用しない。引数は旧アプリとの互換のために残す）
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

    -- 本人の注文で、作成から 24 時間以内のものだけ
    select o.price_with_tax
      into v_price_with_tax
      from public.orders o
     where o.order_id = p_order_id
       and o.user_id = v_uid
       and o.created_at >= now() - interval '24 hours';

    if not found then
        return jsonb_build_object('status', 'error', 'message', '対象の注文が見つかりません');
    end if;

    -- 税込 60 円で 1 star。第 1 位で切り捨て（列が numeric(10,1)）
    v_points := trunc(v_price_with_tax / 60.0, 1);

    insert into public.star_acquisitions (user_id, order_id, category, acquired_points)
    values (v_uid, p_order_id, 2, v_points)
    on conflict (order_id, category) do nothing;

    get diagnostics v_inserted = row_count;

    -- 挿入できたときだけ集計に加算する（二重の呼び出しは何も足さずに success）
    if v_inserted > 0 then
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
        -- sqlerrm は返さない（内部の情報を出さない）。SQLSTATE だけをサーバーのログに残す
        raise warning 'handle_star_acquisition failed: SQLSTATE %', sqlstate;
        return jsonb_build_object('status', 'error', 'message', 'スターの付与に失敗しました');
end;
$function$
;

-- ---------------------------------------------------------------------------
-- 2. use_star_points
--    引数・戻り値（uuid）・例外の文言・期限の近い順の消費は変えない
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.use_star_points(p_user_id uuid, p_order_id text, p_exchange_item_id integer, p_point_used numeric)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$DECLARE
  v_uid UUID;
  v_star_usage_id UUID;
  v_remaining_points NUMERIC(10,1);
  v_record RECORD;
BEGIN
  -- 呼び出し元の確認（SECURITY DEFINER なので、p_user_id をそのまま信用しない）
  v_uid := auth.uid();
  IF v_uid IS NULL OR p_user_id IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION 'ユーザーが認証されていません' USING ERRCODE = '42501';
  END IF;

  -- 入力値の検証
  IF p_point_used <= 0 THEN
    RAISE EXCEPTION 'ポイント数は0より大きい値である必要があります';
  END IF;

  -- 同時の消費で二重に引き当てないよう、利用者の集計の行をロックする
  PERFORM 1
  FROM public.star_aggregations
  WHERE user_id = v_uid
  FOR UPDATE;

  -- 利用可能なポイントの合計を確認
  SELECT COALESCE(SUM(total_points), 0) INTO v_remaining_points
  FROM public.star_aggregations
  WHERE user_id = v_uid;

  -- 利用可能なポイントが足りるか確認
  IF v_remaining_points < p_point_used THEN
    RAISE EXCEPTION '利用可能なポイントが不足しています（利用可能: %, 必要: %）', v_remaining_points, p_point_used;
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
      p_point_used,
      NOW(),
      NOW()
    )
    RETURNING id INTO v_star_usage_id;

    -- 利用するポイントの初期値を設定
    v_remaining_points := p_point_used;

    -- 有効期限が近いものから順にポイントを消費
    FOR v_record IN
      SELECT target_year_month, total_points, expiration_datetime
      FROM public.star_aggregations
      WHERE user_id = v_uid AND total_points > 0
      ORDER BY expiration_datetime ASC
    LOOP
      -- このレコードから消費するポイント量を計算
      DECLARE
        v_points_to_use NUMERIC(10,1);
      BEGIN
        v_points_to_use := LEAST(v_record.total_points, v_remaining_points);

        -- スター集計用テーブルを更新
        UPDATE public.star_aggregations
        SET
          total_points = total_points - v_points_to_use,
          updated_at = NOW()
        WHERE user_id = v_uid AND target_year_month = v_record.target_year_month;

        -- 残りの必要ポイントを減算
        v_remaining_points := v_remaining_points - v_points_to_use;

        -- 必要なポイントをすべて消費したら終了
        EXIT WHEN v_remaining_points <= 0;
      END;
    END LOOP;

    -- すべてのポイントが正しく消費されたか確認
    IF v_remaining_points > 0 THEN
      RAISE EXCEPTION 'ポイントの消費に失敗しました。残りのポイント: %', v_remaining_points;
    END IF;

    -- 成功したらスター利用IDを返す
    RETURN v_star_usage_id;

  EXCEPTION WHEN OTHERS THEN
    -- エラーが発生した場合はロールバック（自動的に行われるが明示的に記述）
    RAISE;
  END;
END;$function$
;

-- ---------------------------------------------------------------------------
-- 3. ポリシー: 書き込み系を外し、本人の行の SELECT だけにする
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "Users can view only their own star acquisitions" ON public.star_acquisitions;

CREATE POLICY "Users can view only their own star acquisitions"
  ON public.star_acquisitions
  AS PERMISSIVE
  FOR SELECT
  TO authenticated
  USING (((SELECT auth.uid()) = user_id));

DROP POLICY IF EXISTS "Users can view only their own star aggregations" ON public.star_aggregations;

CREATE POLICY "Users can view only their own star aggregations"
  ON public.star_aggregations
  AS PERMISSIVE
  FOR SELECT
  TO authenticated
  USING (((SELECT auth.uid()) = user_id));

-- star_usage: SELECT のポリシー（"Users can view only their own star usage data"）は残す
DROP POLICY IF EXISTS "ユーザーは自分のスター利用履歴のみ作成可能" ON public.star_usage;
DROP POLICY IF EXISTS "authenticated user insert star_usage" ON public.star_usage;

-- ---------------------------------------------------------------------------
-- 4. 権限（SELECT は残す。service_role と所有者の権限も残る）
-- ---------------------------------------------------------------------------
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
  ON TABLE public.star_acquisitions, public.star_aggregations, public.star_usage
  FROM PUBLIC, anon, authenticated;

REVOKE ALL
  ON TABLE public.star_acquisitions_archive, public.star_usage_archive
  FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5. 関数の EXECUTE（未ログインで呼べないようにする）
-- ---------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.handle_star_acquisition(uuid, character varying, smallint, numeric)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.handle_star_acquisition(uuid, character varying, smallint, numeric)
  TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.use_star_points(uuid, text, integer, numeric)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.use_star_points(uuid, text, integer, numeric)
  TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 6. 検証（違えば例外にして、適用を止める）
-- ---------------------------------------------------------------------------
DO $do$
DECLARE
  v_tbl   text;
  v_role  text;
  v_priv  text;
  v_col   text;
  v_fn    text;
  v_name  text;
BEGIN
  -- 3 テーブル
  FOREACH v_tbl IN ARRAY ARRAY['star_acquisitions', 'star_aggregations', 'star_usage'] LOOP
    FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
      -- 書き込み系の権限（テーブル単位）が無く、SELECT はある
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES'] LOOP
        IF has_table_privilege(v_role, format('public.%I', v_tbl), v_priv) THEN
          RAISE EXCEPTION '%: % にテーブルの % 権限が残っています', v_tbl, v_role, v_priv;
        END IF;
      END LOOP;

      IF NOT has_table_privilege(v_role, format('public.%I', v_tbl), 'SELECT') THEN
        RAISE EXCEPTION '%: % の SELECT 権限がありません', v_tbl, v_role;
      END IF;

      -- 列単位（has_column_privilege はテーブル単位の権限も含めて判定する）
      FOR v_col IN
        SELECT a.attname FROM pg_attribute a
         WHERE a.attrelid = format('public.%I', v_tbl)::regclass AND a.attnum > 0 AND NOT a.attisdropped
      LOOP
        FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'REFERENCES'] LOOP
          IF has_column_privilege(v_role, format('public.%I', v_tbl), v_col, v_priv) THEN
            RAISE EXCEPTION '%: % に列 % の % 権限が残っています', v_tbl, v_role, v_col, v_priv;
          END IF;
        END LOOP;
      END LOOP;
    END LOOP;

    -- service_role の権限は残っている
    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] LOOP
      IF NOT has_table_privilege('service_role', format('public.%I', v_tbl), v_priv) THEN
        RAISE EXCEPTION '%: service_role の % 権限がありません', v_tbl, v_priv;
      END IF;
    END LOOP;

    -- RLS は有効。書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーは無く、SELECT のポリシーはある
    IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = format('public.%I', v_tbl)::regclass) THEN
      RAISE EXCEPTION '%: RLS が無効です', v_tbl;
    END IF;
    IF EXISTS (
      SELECT 1 FROM pg_policies p
       WHERE p.schemaname = 'public' AND p.tablename = v_tbl AND p.cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL')
    ) THEN
      RAISE EXCEPTION '%: 書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが残っています', v_tbl;
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM pg_policies p
       WHERE p.schemaname = 'public' AND p.tablename = v_tbl AND p.cmd = 'SELECT'
    ) THEN
      RAISE EXCEPTION '%: SELECT のポリシーがありません', v_tbl;
    END IF;
  END LOOP;

  -- アーカイブ 2 テーブル: anon・authenticated にどの権限も無く、service_role の SELECT・INSERT は残る
  FOREACH v_tbl IN ARRAY ARRAY['star_acquisitions_archive', 'star_usage_archive'] LOOP
    FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
      FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES'] LOOP
        IF has_table_privilege(v_role, format('public.%I', v_tbl), v_priv) THEN
          RAISE EXCEPTION '%: % にテーブルの % 権限が残っています', v_tbl, v_role, v_priv;
        END IF;
      END LOOP;
    END LOOP;
    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT'] LOOP
      IF NOT has_table_privilege('service_role', format('public.%I', v_tbl), v_priv) THEN
        RAISE EXCEPTION '%: service_role の % 権限がありません', v_tbl, v_priv;
      END IF;
    END LOOP;
  END LOOP;

  -- 2 つの関数
  FOREACH v_name IN ARRAY ARRAY['handle_star_acquisition', 'use_star_points'] LOOP
    v_fn := CASE v_name
      WHEN 'handle_star_acquisition' THEN 'public.handle_star_acquisition(uuid, character varying, smallint, numeric)'
      ELSE 'public.use_star_points(uuid, text, integer, numeric)'
    END;

    IF (SELECT count(*) FROM pg_proc
         WHERE pronamespace = 'public'::regnamespace AND proname = v_name) <> 1 THEN
      RAISE EXCEPTION '%: オーバーロードが 1 つではありません', v_name;
    END IF;

    IF NOT (SELECT p.prosecdef FROM pg_proc p WHERE p.oid = v_fn::regprocedure) THEN
      RAISE EXCEPTION '%: SECURITY DEFINER ではありません', v_name;
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM pg_proc p, unnest(p.proconfig) AS c
       WHERE p.oid = v_fn::regprocedure AND c LIKE 'search_path=%'
    ) THEN
      RAISE EXCEPTION '%: search_path が固定されていません', v_name;
    END IF;

    IF EXISTS (
      SELECT 1
      FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) AS a
      WHERE p.oid = v_fn::regprocedure
        AND a.grantee = 0
        AND a.privilege_type = 'EXECUTE'
    ) THEN
      RAISE EXCEPTION '%: PUBLIC に EXECUTE が残っています', v_name;
    END IF;
    IF has_function_privilege('anon', v_fn, 'EXECUTE') THEN
      RAISE EXCEPTION '%: anon に EXECUTE が残っています', v_name;
    END IF;
    IF NOT has_function_privilege('authenticated', v_fn, 'EXECUTE') THEN
      RAISE EXCEPTION '%: authenticated に EXECUTE がありません', v_name;
    END IF;
    IF NOT has_function_privilege('service_role', v_fn, 'EXECUTE') THEN
      RAISE EXCEPTION '%: service_role に EXECUTE がありません', v_name;
    END IF;
  END LOOP;
END
$do$;
