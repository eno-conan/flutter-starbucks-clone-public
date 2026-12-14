-- Issue #1094: pre_signup_users の SELECT / UPDATE / DELETE / TRUNCATE が anon・authenticated に
-- 閉じていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261024120100_lock_down_pre_signup_users.sql 以降で通る。
begin;

create extension if not exists pgtap with schema extensions;

select plan(11);

insert into public.pre_signup_users (token, email, expires_at)
values (repeat('a', 32), 'lockdown-select@example.test', now());

-- ---------------------------------------------------------------------------
-- 1. ポリシーと権限の定義
-- ---------------------------------------------------------------------------
select ok(
  not has_table_privilege('anon', 'public.pre_signup_users', 'SELECT'),
  'anon にテーブルの SELECT 権限が無い'
);

select ok(
  not has_table_privilege('authenticated', 'public.pre_signup_users', 'SELECT'),
  'authenticated にテーブルの SELECT 権限が無い'
);

-- ---------------------------------------------------------------------------
-- 2. anon は読み書きできない
-- ---------------------------------------------------------------------------
set local role anon;

select throws_ok(
  $$ select * from public.pre_signup_users $$,
  '42501', null, 'anon は SELECT できない'
);
select throws_ok(
  $$ update public.pre_signup_users set email = 'x@example.test' $$,
  '42501', null, 'anon は UPDATE できない'
);
select throws_ok(
  $$ delete from public.pre_signup_users $$,
  '42501', null, 'anon は DELETE できない'
);
select throws_ok(
  $$ truncate public.pre_signup_users $$,
  '42501', null, 'anon は TRUNCATE できない'
);

reset role;

-- ---------------------------------------------------------------------------
-- 3. authenticated も読み書きできない
-- ---------------------------------------------------------------------------
set local role authenticated;

select throws_ok(
  $$ select * from public.pre_signup_users $$,
  '42501', null, 'authenticated は SELECT できない'
);
select throws_ok(
  $$ update public.pre_signup_users set email = 'x@example.test' $$,
  '42501', null, 'authenticated は UPDATE できない'
);
select throws_ok(
  $$ delete from public.pre_signup_users $$,
  '42501', null, 'authenticated は DELETE できない'
);
select throws_ok(
  $$ truncate public.pre_signup_users $$,
  '42501', null, 'authenticated は TRUNCATE できない'
);

reset role;

-- ---------------------------------------------------------------------------
-- 4. service_role は読める
-- ---------------------------------------------------------------------------
set local role service_role;

select lives_ok(
  $$ select * from public.pre_signup_users $$,
  'service_role は SELECT できる'
);

reset role;

select * from finish();

rollback;
