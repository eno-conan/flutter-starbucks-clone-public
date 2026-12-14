-- Issue #1141: check_signup_email_exists の実行権限のテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261028120000_revoke_public_execute_check_signup_email_exists.sql 以降で通る。
begin;

create extension if not exists pgtap with schema extensions;

select plan(9);

-- テストデータ（postgres で投入する）
insert into auth.users (id, email)
values ('00000000-0000-0000-0000-0000000011a1', 'registered-1141@example.test');

-- ---------------------------------------------------------------------------
-- 1. 権限: PUBLIC・anon・authenticated は不可、service_role は可
-- ---------------------------------------------------------------------------
select ok(
  not has_function_privilege('anon', 'public.check_signup_email_exists(text)', 'EXECUTE'),
  'anon は EXECUTE できない'
);

select ok(
  not has_function_privilege('authenticated', 'public.check_signup_email_exists(text)', 'EXECUTE'),
  'authenticated は EXECUTE できない'
);

select ok(
  not exists (
    select 1
      from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) as a
     where p.oid = 'public.check_signup_email_exists(text)'::regprocedure
       and a.grantee = 0
       and a.privilege_type = 'EXECUTE'
  ),
  'PUBLIC には EXECUTE がない'
);

select ok(
  has_function_privilege('service_role', 'public.check_signup_email_exists(text)', 'EXECUTE'),
  'service_role は EXECUTE できる'
);

-- ---------------------------------------------------------------------------
-- 2. 実際に呼んだときの挙動
-- ---------------------------------------------------------------------------
set local role anon;
select throws_ok(
  $$select public.check_signup_email_exists('registered-1141@example.test')$$,
  '42501', null, 'anon が呼ぶと permission denied'
);
reset role;

set local role authenticated;
select throws_ok(
  $$select public.check_signup_email_exists('registered-1141@example.test')$$,
  '42501', null, 'authenticated が呼ぶと permission denied'
);
reset role;

set local role service_role;
select is(
  public.check_signup_email_exists('registered-1141@example.test'),
  true,
  'service_role: 登録済みのメールアドレスは true'
);
select is(
  public.check_signup_email_exists('not-registered-1141@example.test'),
  false,
  'service_role: 未登録のメールアドレスは false'
);
reset role;

-- ---------------------------------------------------------------------------
-- 3. 関数の定義（SECURITY DEFINER と search_path の固定を維持している）
-- ---------------------------------------------------------------------------
select ok(
  (select p.prosecdef
          and exists (select 1 from unnest(p.proconfig) as c where c like 'search_path=%')
     from pg_proc p
    where p.oid = 'public.check_signup_email_exists(text)'::regprocedure),
  '関数は SECURITY DEFINER で、search_path が固定されている'
);

select * from finish();

rollback;
