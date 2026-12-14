-- Issue #1360: user_fcm_tokens・user_mail_settings・user_profile_details のポリシーの対象を authenticated だけにする
--
-- 背景: 3 表の ALL ポリシー（と、2 表の deny_delete）は対象ロールが public（anon を含む）だった。
--       auth.uid() が null の anon は条件を満たさないので、今すぐ書き込めるわけではないが、
--       防御が RLS の条件 1 つだけになっていた。anon の書き込み権限（GRANT）は #1296（20261115110000）で取り消し済み。
--       ここでは RLS 側も、本人（authenticated）にだけ効くようにして、二重にする。
--
-- 動作は変わらない: using / with check の中身は ALTER POLICY で触らない。
--   anon は、これまでも条件を満たさず 0 行、これからはポリシー自体が無く 0 行。
--   アプリ・Edge Function（completeSignup・pushNotify）は authenticated か service_role で使っている。
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #   select tablename, policyname, cmd, roles
-- #     from pg_policies
-- #    where schemaname = 'public'
-- #      and tablename in ('user_fcm_tokens', 'user_mail_settings', 'user_profile_details')
-- #    order by 1, 2;
-- #   適用前: 5 件（fcm の ALL・mail の ALL と deny_delete・profile の ALL と deny_delete）の roles が {public}
-- #   適用後: 5 件とも roles が {authenticated}
-- ###########################################################################

ALTER POLICY "Allow users to do everything on their own fcm_token"
  ON public.user_fcm_tokens TO authenticated;

ALTER POLICY "user_mail_settings_access_policy"
  ON public.user_mail_settings TO authenticated;

ALTER POLICY "user_mail_settings_deny_delete"
  ON public.user_mail_settings TO authenticated;

ALTER POLICY "user_profile_details_access_policy"
  ON public.user_profile_details TO authenticated;

ALTER POLICY "user_profile_details_deny_delete"
  ON public.user_profile_details TO authenticated;

-- 検証: 3 表のポリシーが全て authenticated だけを対象にし、RLS が有効で、ALL の条件が本人の行のままであること
DO $do$
DECLARE
  v_table text;
BEGIN
  FOREACH v_table IN ARRAY ARRAY['user_fcm_tokens', 'user_mail_settings', 'user_profile_details'] LOOP
    IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = format('public.%I', v_table)::regclass) THEN
      RAISE EXCEPTION '%: RLS が無効です', v_table;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = v_table) THEN
      RAISE EXCEPTION '%: ポリシーがありません', v_table;
    END IF;

    IF EXISTS (
      SELECT 1 FROM pg_policies p
       WHERE p.schemaname = 'public' AND p.tablename = v_table
         AND p.roles IS DISTINCT FROM ARRAY['authenticated']::name[]
    ) THEN
      RAISE EXCEPTION '%: authenticated 以外が対象のポリシーが残っています', v_table;
    END IF;

    IF EXISTS (
      SELECT 1 FROM pg_policies p
       WHERE p.schemaname = 'public' AND p.tablename = v_table AND p.cmd = 'ALL'
         AND (p.qual IS DISTINCT FROM '(( SELECT auth.uid() AS uid) = user_id)'
              OR p.with_check IS DISTINCT FROM '(( SELECT auth.uid() AS uid) = user_id)')
    ) THEN
      RAISE EXCEPTION '%: ALL ポリシーの条件が「本人の行のみ」ではありません', v_table;
    END IF;
  END LOOP;
END
$do$;
