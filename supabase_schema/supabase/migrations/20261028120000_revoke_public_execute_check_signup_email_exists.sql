-- Issue #1141: check_signup_email_exists の EXECUTE を service_role だけにする
--
-- 変更前の問題:
--   20260223100000_revoke_rpc_check_signup_email_exists.sql は anon / authenticated から
--   EXECUTE を外したつもりだったが、PUBLIC からは外していなかった。
--   さらに関数は 20260221140000 で DROP → CREATE されており、PostgreSQL は新しい関数に
--   PUBLIC への EXECUTE を与える。anon は PUBLIC 経由で呼べる見込みで、
--   /rest/v1/rpc/check_signup_email_exists から任意のメールアドレスの登録有無を、
--   Edge Function（checkEmailExists / createPreSignupUser）のレート制限なしで調べられる。
--
-- このマイグレーション（権限の変更のみ。関数の本体・戻り値は変えない）:
--   PUBLIC・anon・authenticated から EXECUTE を外し、service_role にだけ付与する。
--   外した結果が残っていないことを検証し、残っていたら例外にしてロールバックする
--   （別の grantor が付与した ACL は REVOKE で外れないことがある）。
--
-- アプリの正規経路への影響: なし。
--   呼び出し元は Edge Function checkEmailExists / createPreSignupUser だけで、どちらも
--   service_role で RPC を呼ぶ。Flutter アプリはこの RPC を直接呼ばない。
-- 既存行への影響: なし（関数の権限のみ）。
-- 再実行: REVOKE / GRANT は冪等。

REVOKE ALL ON FUNCTION public.check_signup_email_exists(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.check_signup_email_exists(text) TO service_role;

DO $do$
DECLARE
  v_role text;
BEGIN
  FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    IF has_function_privilege(v_role, 'public.check_signup_email_exists(text)', 'EXECUTE') THEN
      RAISE EXCEPTION 'check_signup_email_exists: % に EXECUTE が残っています。aclexplode で確認し、その grantor で REVOKE する', v_role;
    END IF;
  END LOOP;

  IF EXISTS (
    SELECT 1
    FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) AS a
    WHERE p.oid = 'public.check_signup_email_exists(text)'::regprocedure
      AND a.grantee = 0
      AND a.privilege_type = 'EXECUTE'
  ) THEN
    RAISE EXCEPTION 'check_signup_email_exists: PUBLIC に EXECUTE が残っています';
  END IF;

  IF NOT has_function_privilege('service_role', 'public.check_signup_email_exists(text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'check_signup_email_exists: service_role に EXECUTE がありません';
  END IF;
END
$do$;

COMMENT ON FUNCTION public.check_signup_email_exists(text) IS
  'auth.users にメールアドレスがあるかを返す。実行できるのは service_role だけ（Edge Function '
  'checkEmailExists / createPreSignupUser がレート制限つきで呼ぶ）。'
  'SECURITY DEFINER が必要な理由: auth スキーマの auth.users は anon / authenticated から読めないため、'
  '関数の所有者の権限で EXISTS の結果（boolean）だけを返す。';
