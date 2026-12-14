-- Issue #1094: pre_signup_users の RLS 修正（フェーズ1: RPC の追加）
--
-- 変更前の問題:
--   20250429052708_create_rpc_check_signup_email_exists.sql が select_pre_signup_users
--   (FOR SELECT TO public USING (true)) を作ったため、anon を含む誰でも pre_signup_users の
--   全行（email・token）を REST から読める。token を知れば他人のメールアドレスで本登録できてしまう。
--
-- このマイグレーション（旧アプリを壊さない追加と強化のみ。テーブルの SELECT / INSERT 権限とポリシーは変えない）:
--   0. anon・authenticated から SELECT / INSERT 以外のテーブル権限（UPDATE / DELETE / TRUNCATE /
--      REFERENCES / TRIGGER）を先に外す。旧アプリが使うのは SELECT と INSERT だけなので影響しない。
--      権限チェックは RLS より先に走るため、実環境に未知の UPDATE 許可ポリシーがあっても書き換えを防げる。
--      SELECT / INSERT は旧アプリのため 20261024120100 まで残す。
--   1. 本登録画面が token から email を引くための RPC を追加する。
--      返すのは email と expires_at だけ（id / token / created_at は返さない）。期限切れの行は返さない。
--   2. set_expires_at トリガー関数を強化する。従来は NEW.created_at + 30 分で expires_at を決めており、
--      created_at を anon が INSERT で指定できるため、created_at='2099-01-01' の行で expires_at も
--      2099 年になり、RPC の期限チェックを通り続けた（他人のメールアドレスの事前乗っ取り）。
--      また未来日付の行を入れると、メール単位のレート制限（created_at の件数）で永久に 429 になる。
--      クライアントが指定した created_at / expires_at は無効化し、常にサーバー時刻から決める。
--   3. RPC の WHERE に created_at / expires_at の整合チェックを入れる（トリガー修正前に仕込まれた行への多層防御）。
--   4. 異常な既存行（created_at が未来、または期限が 31 分より長い）を削除する。
--      正規の行はトリガーで created_at + 30 分なので該当しない。
--   旧アプリは created_at / expires_at を意味のある値として送っていないため、影響しない。
--
-- 適用順序（Issue #1094）:
--   1. 本マイグレーション（20261024120000）: アプリ更新前に適用してよい
--   2. 新アプリ（RPC + Edge Function createPreSignupUser）をリリースし、普及させる
--   3. 20261024120100: anon・authenticated の全権限の剥奪（旧アプリの仮登録・本登録が失敗する）

REVOKE UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON TABLE public.pre_signup_users FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.set_expires_at()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  -- クライアントが指定した created_at / expires_at は信用しない
  NEW.created_at := now();
  NEW.expires_at := now() + INTERVAL '30 minutes';
  RETURN NEW;
END;
$function$;

DO $do$
DECLARE
  v_deleted integer;
BEGIN
  DELETE FROM public.pre_signup_users
  WHERE created_at > now() + INTERVAL '1 minute'
     OR expires_at > created_at + INTERVAL '31 minutes';
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  RAISE NOTICE 'pre_signup_users: deleted % abnormal row(s)', v_deleted;
END
$do$;

DROP FUNCTION IF EXISTS public.get_pre_signup_user_by_token(text);

CREATE FUNCTION public.get_pre_signup_user_by_token(p_token text)
 RETURNS TABLE(email text, expires_at timestamptz)
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT p.email, p.expires_at
  FROM public.pre_signup_users AS p
  WHERE p.token = p_token
    AND p.created_at <= now()
    AND p.expires_at > now()
    AND p.expires_at <= p.created_at + INTERVAL '30 minutes'
  LIMIT 1;
$function$;

REVOKE ALL ON FUNCTION public.get_pre_signup_user_by_token(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_pre_signup_user_by_token(text) TO anon, authenticated, service_role;

COMMENT ON FUNCTION public.get_pre_signup_user_by_token(text) IS
  '仮登録トークンから email と有効期限を返す（期限切れ・不明なトークンは 0 行）。'
  'SECURITY DEFINER が必要な理由: 本登録画面は未ログイン（anon）で呼ぶが、pre_signup_users は '
  'anon に SELECT を許可しない（全件漏洩の防止）。RLS をバイパスして token 完全一致の1行・'
  '2列（email, expires_at）だけを返すことで、テーブルの直接公開なしに本登録を成立させる。';
