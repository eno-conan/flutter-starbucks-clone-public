-- Issue #1360: user_fcm_tokens・user_mail_settings・user_profile_details のポリシーが authenticated だけを対象にすることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261117100000_restrict_own_row_policies_to_authenticated.sql が適用済みであること。
begin;

create extension if not exists pgtap with schema extensions;

select plan(8);

insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000001360a1', 'policy-a-1360@example.test'),
  ('00000000-0000-0000-0000-0000001360b1', 'policy-b-1360@example.test');

insert into public.user_fcm_tokens (user_id, device_id, fcm_token)
values ('00000000-0000-0000-0000-0000001360a1', 'device-1360-a', 'value-1360-a');

insert into public.user_mail_settings (user_id)
values ('00000000-0000-0000-0000-0000001360a1');

insert into public.user_profile_details (user_id)
values ('00000000-0000-0000-0000-0000001360a1');

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public'
      and tablename in ('user_fcm_tokens', 'user_mail_settings', 'user_profile_details')
      and roles is distinct from array['authenticated']::name[]),
  0,
  '3 表のポリシーは、全て authenticated だけを対象にしている'
);

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public'
      and tablename in ('user_fcm_tokens', 'user_mail_settings', 'user_profile_details')),
  5,
  '3 表のポリシーは 5 件（fcm の ALL・mail の ALL と deny_delete・profile の ALL と deny_delete）のまま'
);

-- anon は 0 行（対象のポリシーが無いので見えない）
set local role anon;

select is((select count(*)::int from public.user_fcm_tokens), 0, 'user_fcm_tokens: anon には 1 行も見えない');
select is((select count(*)::int from public.user_mail_settings), 0, 'user_mail_settings: anon には 1 行も見えない');
select is((select count(*)::int from public.user_profile_details), 0, 'user_profile_details: anon には 1 行も見えない');

reset role;

-- 本人（authenticated）は、これまでどおり自分の行が見える
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000001360a1","role":"authenticated"}', true);
set local role authenticated;

select is((select count(*)::int from public.user_fcm_tokens), 1, 'user_fcm_tokens: 本人には自分の行が見える');
select is((select count(*)::int from public.user_mail_settings), 1, 'user_mail_settings: 本人には自分の行が見える');

-- 他の利用者（B）には A の行が見えない
reset role;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000001360b1","role":"authenticated"}', true);
set local role authenticated;

select is((select count(*)::int from public.user_profile_details), 0, 'user_profile_details: 他の利用者には、A の行が見えない');

select * from finish();
rollback;
