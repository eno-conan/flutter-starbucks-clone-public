-- Issue #1094: pre_signup_users の INSERT が service_role だけに閉じていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261024120100_lock_down_pre_signup_users.sql 適用後に通る。
begin;

create extension if not exists pgtap with schema extensions;

select plan(8);

-- ---------------------------------------------------------------------------
-- 1. ポリシー・RLS・権限の定義
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'pre_signup_users'),
  0,
  'pre_signup_users のポリシーが 0 件'
);

select ok(
  (select relrowsecurity from pg_class
    where oid = 'public.pre_signup_users'::regclass),
  'RLS は有効のまま'
);

select ok(
  not has_table_privilege('anon', 'public.pre_signup_users', 'INSERT'),
  'anon にテーブルの INSERT 権限が無い'
);

select ok(
  not has_table_privilege('authenticated', 'public.pre_signup_users', 'INSERT'),
  'authenticated にテーブルの INSERT 権限が無い'
);

-- ---------------------------------------------------------------------------
-- 2. anon / authenticated は INSERT できない
-- ---------------------------------------------------------------------------
set local role anon;

select throws_ok(
  $$ insert into public.pre_signup_users (token, email, expires_at)
     values (repeat('a', 32), 'anon-insert@example.test', now()) $$,
  '42501', null, 'anon は INSERT できない'
);

reset role;
set local role authenticated;

select throws_ok(
  $$ insert into public.pre_signup_users (token, email, expires_at)
     values (repeat('b', 32), 'auth-insert@example.test', now()) $$,
  '42501', null, 'authenticated は INSERT できない'
);

reset role;

-- ---------------------------------------------------------------------------
-- 3. service_role は INSERT でき、set_expires_at トリガーが生きている
-- ---------------------------------------------------------------------------
set local role service_role;

select lives_ok(
  $$ insert into public.pre_signup_users (token, email, expires_at)
     values (repeat('c', 32), 'service-insert@example.test', now()) $$,
  'service_role は INSERT できる'
);

reset role;

select is(
  (select expires_at - created_at from public.pre_signup_users
    where token = repeat('c', 32)),
  interval '30 minutes',
  'expires_at は created_at + 30 分（トリガーが生きている）'
);

select * from finish();

rollback;
