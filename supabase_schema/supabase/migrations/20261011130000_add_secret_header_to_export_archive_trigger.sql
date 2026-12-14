-- Issue #979: アーカイブエクスポート Edge Function (exportArchiveToStorage) を未認証で起動できる問題への対応
--
-- 正規の呼び出し元は pg_cron → trigger_export_archive_to_storage() → net.http_post() だけ。
-- この関数は Authorization ヘッダーを付けられず、Edge Function は verify_jwt = false で
-- 公開されているため、次の2つを行う。
--
-- 1. Vault の共有シークレットを `x-export-secret` ヘッダーで送る
--    Edge Function 側 (exportArchiveToStorage/auth.ts) が EXPORT_ARCHIVE_SECRET と照合する。
--    Vault にシークレットが無い間はヘッダーを付けずに呼ぶ（Edge Function が monitor モードの間は
--    そのまま動く。enforce にする前に、Vault への登録と動作確認を済ませること）。
--
-- 2. この関数の実行権限を service_role だけにする
--    Supabase の public スキーマでは、新しい関数に anon / authenticated の実行権限が
--    既定で付く。元のマイグレーションは service_role への GRANT だけで REVOKE が無いため、
--    REST の RPC（/rest/v1/rpc/trigger_export_archive_to_storage）から誰でも起動できた。
--    pg_cron は関数の所有者（postgres）として実行するため、REVOKE の影響を受けない。
--
-- 事前に Vault へ登録する（SQL Editor で一度だけ。値は十分に長いランダム文字列にする）:
--   SELECT vault.create_secret('<ランダムな値>', 'export_archive_secret');
-- 同じ値を GitHub Secrets の EXPORT_ARCHIVE_SECRET に登録する（Edge Function の secret に同期される）。
-- 値は会話・コミット・ログに残さないこと。

CREATE OR REPLACE FUNCTION public.trigger_export_archive_to_storage()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'vault', 'net'
AS $$
DECLARE
    v_url        text;
    v_secret     text;
    v_headers    jsonb;
    v_request_id bigint;
BEGIN
    SELECT decrypted_secret INTO v_url
    FROM vault.decrypted_secrets
    WHERE name = 'supabase_url';

    SELECT decrypted_secret INTO v_secret
    FROM vault.decrypted_secrets
    WHERE name = 'export_archive_secret';

    v_url := v_url || '/functions/v1/exportArchiveToStorage';

    v_headers := jsonb_build_object('Content-Type', 'application/json');
    IF v_secret IS NOT NULL AND v_secret <> '' THEN
        v_headers := v_headers || jsonb_build_object('x-export-secret', v_secret);
    END IF;

    SELECT net.http_post(
        url     := v_url,
        headers := v_headers,
        body    := '{}'::jsonb
    ) INTO v_request_id;

    RETURN jsonb_build_object('request_id', v_request_id);
END;
$$;

-- 実行できるのは service_role だけ（anon / authenticated / PUBLIC からは REST の RPC で呼べない）
REVOKE EXECUTE ON FUNCTION public.trigger_export_archive_to_storage() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.trigger_export_archive_to_storage() TO service_role;
