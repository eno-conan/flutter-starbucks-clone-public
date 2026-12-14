-- Issue #1094: pre_signup_users の RLS 修正（フェーズ2: anon・authenticated の締め付け）
--
-- 変更前の問題:
--   - select_pre_signup_users (FOR SELECT TO public USING (true)) により、誰でも全行（email・token）を読める。
--   - insert_policy (WITH CHECK (true)) により、誰でも任意の email へ仮登録メールを送らせられる（メール爆撃）。
--   - anon / authenticated にテーブルの全権限（TRUNCATE 等）が grant されたままになっている。
--
-- 注意（適用タイミング）:
--   リリース済みの旧アプリは from('pre_signup_users').select().eq('token', …) と
--   .insert().select()（INSERT ... RETURNING）を直接呼ぶ。
--   適用すると旧アプリの仮登録（INSERT の RETURNING）と本登録（token での SELECT）の両方が止まる。
--   新アプリ（get_pre_signup_user_by_token RPC + Edge Function createPreSignupUser）が
--   普及してから適用すること。暫定の INSERT 許可は作らない（SELECT 権限なしでは旧アプリの
--   仮登録は救えず、攻撃面だけが残るため）。
--
-- 内容:
--   - RLS を有効にし、pre_signup_users の全ポリシー（insert_policy を含む）を DROP する
--     （実環境にどのポリシーがあっても収束させる。ポリシー 0 件 = service_role 以外は全拒否）
--   - anon / authenticated のテーブル権限を全て外す
--   - 以降、書き込みは service_role（Edge Function createPreSignupUser）だけ
--
-- 影響:
--   - INSERT を契機にする Database Webhook（sendMailRegisterUser）は、INSERT を行うロールに
--     依存しないので、Edge Function (service_role) の INSERT でも動き続ける
--   - service_role の権限は触らない。cleanup_expired_pre_signup_users は SECURITY DEFINER で影響なし
--   - 既存行は変更しない（異常行は 20261024120000 で削除済み）。set_expires_at トリガーも変更しない

ALTER TABLE public.pre_signup_users ENABLE ROW LEVEL SECURITY;

DO $do$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT policyname
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'pre_signup_users'
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.pre_signup_users', r.policyname);
  END LOOP;
END
$do$;

REVOKE ALL ON TABLE public.pre_signup_users FROM PUBLIC, anon, authenticated;

-- 検証: 権限・ポリシーが残っていたら例外にして、トランザクションごとロールバックする
-- （別の grantor が付与した ACL は上の REVOKE で外れないことがある。db push が無音で不完全に終わらないようにする）
DO $do$
DECLARE
  v_role text;
  v_priv text;
  v_left text := '';
BEGIN
  FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] LOOP
      IF has_table_privilege(v_role, 'public.pre_signup_users', v_priv)
         OR (v_priv IN ('SELECT', 'INSERT', 'UPDATE', 'REFERENCES')
             AND has_any_column_privilege(v_role, 'public.pre_signup_users', v_priv)) THEN
        v_left := v_left || format(' %s %s,', v_role, v_priv);
      END IF;
    END LOOP;
  END LOOP;

  IF v_left <> '' THEN
    RAISE EXCEPTION 'pre_signup_users の権限が残っています:%。別の grantor が付与した ACL の可能性。aclexplode で確認し、その grantor で REVOKE する',
      rtrim(v_left, ',');
  END IF;

  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'pre_signup_users') THEN
    RAISE EXCEPTION 'pre_signup_users のポリシーが残っています';
  END IF;

  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.pre_signup_users'::regclass) THEN
    RAISE EXCEPTION 'pre_signup_users の RLS が無効です';
  END IF;
END
$do$;
