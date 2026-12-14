-- Issue #1188: Database Webhook を、ダッシュボードの手作業ではなくマイグレーションで定義する
--
-- これまで pushNotify（orders の UPDATE）と sendMailRegisterUser（pre_signup_users の INSERT）は、
-- ダッシュボードで作った Webhook（= supabase_functions.http_request を呼ぶトリガー）から呼ばれていた。
-- 環境を作り直す（supabase db reset・新規プロジェクト・preview branch）と再現されず、
-- 通知とメール送信が黙って止まっていた。
--
-- ■ なぜ supabase_functions.http_request を使わないか
--   http_request の引数（URL・ヘッダー）はトリガー定義に文字列で埋め込む作りで、Vault を読めない。
--   service_role キーを Authorization ヘッダーに入れると SQL に直書きすることになり、Git に漏れる。
--   そこで、Vault から URL とキーを読んで pg_net で POST する専用のトリガー関数を用意する
--   （既存の trigger_export_archive_to_storage と同じ作り）。
--   ペイロードは Database Webhook と同じ形（type / table / schema / record / old_record）にしてあり、
--   Edge Function 側は変更不要。
--
-- ■ 事前に Vault へ登録する（SQL Editor で一度だけ。本番は適用前に必ず行う）
--     SELECT vault.create_secret('https://<project-ref>.supabase.co', 'supabase_url');  -- 登録済みならそのまま
--     SELECT vault.create_secret('<service_role キー>', 'service_role_key');
--   service_role キーは会話・コミット・ログに残さない。
--   ローカルは `npm run db:reset` が scripts/setupLocalVault.js で登録する。
--
-- ■ 二重発火の防止（本番にはダッシュボードで作った Webhook が既にある）
--   このマイグレーションは、orders の pushNotify 宛て・pre_signup_users の sendMailRegisterUser 宛ての
--   http_request トリガー（= ダッシュボードの Webhook。URL で判別する）を削除してから、新しいトリガーを作る。
--   1 ファイルは 1 つのトランザクションで適用される前提なので、「両方が動く」時間も
--   「どちらも動かない」時間も無い。別の関数宛ての Webhook は触らず、NOTICE に残す。
--   既存の Webhook があるのに Vault が未登録なら、削除すると通知とメールが止まるため、
--   エラーで中断する（何も変更されない）。Vault に登録してから再実行する。
--   Webhook が無い環境（db reset・新規プロジェクト）では、削除は何もせず、Vault が空でも通る。
--
-- ■ Vault が未登録のまま発火した場合
--   orders / pre_signup_users の更新は止めない。WARNING をログに出して、呼び出しを見送る。

-- pg_net（net.http_post）。Edge Function 呼び出しトリガー関数の 20260319000003 と同じ
CREATE EXTENSION IF NOT EXISTS pg_net SCHEMA extensions;

-- ---------------------------------------------------------------------------
-- 1. トリガー関数: Edge Function を Database Webhook と同じ形式で呼ぶ
--    TG_ARGV[0] = Edge Function 名（例: pushNotify）
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.invoke_edge_function_webhook()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
    v_function_name text := TG_ARGV[0];
    v_base_url      text;
    v_service_key   text;
    v_payload       jsonb;
    v_request_id    bigint;
BEGIN
    -- URL のパスに入れる値なので、関数名は英数字・_・- に限る（トリガー定義の誤りを早く落とす）
    IF v_function_name IS NULL OR v_function_name !~ '^[A-Za-z0-9_-]+$' THEN
        RAISE EXCEPTION 'invoke_edge_function_webhook: Edge Function 名が不正です (TG_ARGV[0])';
    END IF;

    -- Vault の読み取り・pg_net の登録のどちらが失敗しても、本体の更新（注文・仮登録）は止めない。
    -- 失敗は WARNING としてログに残す（SQLERRM に Vault の値は含まれない）
    BEGIN
        SELECT btrim(decrypted_secret) INTO v_base_url
        FROM vault.decrypted_secrets
        WHERE name = 'supabase_url';

        SELECT btrim(decrypted_secret) INTO v_service_key
        FROM vault.decrypted_secrets
        WHERE name = 'service_role_key';

        IF coalesce(v_base_url, '') = '' OR coalesce(v_service_key, '') = '' THEN
            RAISE WARNING 'invoke_edge_function_webhook: Vault に supabase_url / service_role_key が未登録のため % を呼べません (table=%.%)',
                v_function_name, TG_TABLE_SCHEMA, TG_TABLE_NAME;
            RETURN NULL;
        END IF;

        -- Database Webhook のペイロードと同じ形。INSERT の old_record は null
        v_payload := jsonb_build_object(
            'type',       TG_OP,
            'table',      TG_TABLE_NAME,
            'schema',     TG_TABLE_SCHEMA,
            'record',     CASE WHEN TG_OP = 'DELETE' THEN NULL ELSE to_jsonb(NEW) END,
            'old_record', CASE WHEN TG_OP = 'INSERT' THEN NULL ELSE to_jsonb(OLD) END
        );

        SELECT net.http_post(
            url                  := rtrim(v_base_url, '/') || '/functions/v1/' || v_function_name,
            body                 := v_payload,
            headers              := jsonb_build_object(
                'Content-Type',  'application/json',
                'Authorization', 'Bearer ' || v_service_key
            ),
            timeout_milliseconds := 5000
        ) INTO v_request_id;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'invoke_edge_function_webhook: % の呼び出しを登録できませんでした (table=%.%): %',
            v_function_name, TG_TABLE_SCHEMA, TG_TABLE_NAME, SQLERRM;
    END;

    RETURN NULL;  -- AFTER トリガーの戻り値は無視される
END;
$$;

COMMENT ON FUNCTION public.invoke_edge_function_webhook() IS
    'Database Webhook 相当のトリガー関数。Vault（supabase_url / service_role_key）を読んで Edge Function を pg_net で呼ぶ。引数: Edge Function 名。SECURITY DEFINER の理由: 更新を行う anon / authenticated / service_role は Vault を読めないため、所有者の権限で読む。値は呼び出し元に返さない (Issue #1188)';

-- トリガーからしか使わない。REST の RPC（/rest/v1/rpc/...）に公開しない
REVOKE EXECUTE ON FUNCTION public.invoke_edge_function_webhook() FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. ダッシュボードで作った既存の Webhook を削除する（二重発火の防止）
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    v_http_request regproc := to_regproc('supabase_functions.http_request');
    v_has_vault    boolean := false;
    v_legacy       record;
BEGIN
    IF v_http_request IS NOT NULL THEN
        IF to_regclass('vault.decrypted_secrets') IS NOT NULL THEN
            EXECUTE $q$
                SELECT count(*) = 2
                FROM vault.decrypted_secrets
                WHERE name IN ('supabase_url', 'service_role_key')
                  AND coalesce(decrypted_secret, '') <> ''
            $q$ INTO v_has_vault;
        END IF;

        FOR v_legacy IN
            SELECT t.tgname,
                   t.tgrelid::regclass AS table_name,
                   -- http_request の第 1 引数が URL。tgargs は NUL 区切りで、encode(.., 'escape') では \000 になる
                   split_part(encode(t.tgargs, 'escape'), '\000', 1) AS target_url,
                   (t.tgrelid = 'public.orders'::regclass
                        AND split_part(encode(t.tgargs, 'escape'), '\000', 1) ~ '/functions/v1/pushNotify/?$')
                   OR (t.tgrelid = 'public.pre_signup_users'::regclass
                        AND split_part(encode(t.tgargs, 'escape'), '\000', 1) ~ '/functions/v1/sendMailRegisterUser/?$')
                   AS is_ours
            FROM pg_trigger t
            WHERE t.tgfoid = v_http_request
              AND NOT t.tgisinternal
              AND t.tgrelid IN ('public.orders'::regclass, 'public.pre_signup_users'::regclass)
            ORDER BY t.tgrelid::regclass::text, t.tgname
        LOOP
            IF NOT v_legacy.is_ours THEN
                -- 別の関数宛ての Webhook は、置き換え対象ではないので触らない
                RAISE NOTICE 'このマイグレーションの対象外の http_request トリガーを残しました: % on %（URL: %）',
                    v_legacy.tgname, v_legacy.table_name, v_legacy.target_url;
                CONTINUE;
            END IF;

            IF NOT v_has_vault THEN
                RAISE EXCEPTION
                    '既存の Database Webhook (% on %) があります。Vault に supabase_url と service_role_key を登録してから、このマイグレーションを適用してください（Issue #1188）。削除すると通知とメール送信が止まるため、何も変更せず中断します',
                    v_legacy.tgname, v_legacy.table_name;
            END IF;

            EXECUTE format('DROP TRIGGER %I ON %s', v_legacy.tgname, v_legacy.table_name);
            RAISE NOTICE '既存の Database Webhook を削除しました: % on %（マイグレーションのトリガーに置き換え）',
                v_legacy.tgname, v_legacy.table_name;
        END LOOP;
    END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. トリガーを作る（対象・イベントは functions/README.md の Webhook 表のとおり）
-- ---------------------------------------------------------------------------
-- pushNotify: orders の UPDATE のみ。provided_status の絞り込みは Edge Function 側で行う
DROP TRIGGER IF EXISTS trg_orders_update_push_notify ON public.orders;
CREATE TRIGGER trg_orders_update_push_notify
    AFTER UPDATE ON public.orders
    FOR EACH ROW
    EXECUTE FUNCTION public.invoke_edge_function_webhook('pushNotify');

-- sendMailRegisterUser: pre_signup_users の INSERT のみ
DROP TRIGGER IF EXISTS trg_pre_signup_users_insert_send_mail ON public.pre_signup_users;
CREATE TRIGGER trg_pre_signup_users_insert_send_mail
    AFTER INSERT ON public.pre_signup_users
    FOR EACH ROW
    EXECUTE FUNCTION public.invoke_edge_function_webhook('sendMailRegisterUser');
