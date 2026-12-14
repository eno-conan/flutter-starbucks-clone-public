-- security レビュー M2: store_profiles の書き込みが service_role だけに閉じていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261102130000_lock_down_store_profiles_writes.sql 適用後に通る。
-- 前提: seed.sql が public.stores に 1 件以上投入している（supabase test db は seed 済みの DB で動く）。
begin;

create extension if not exists pgtap with schema extensions;

select plan(38);

select ok(
  (select count(*) from public.stores) > 0,
  '前提: public.stores に店舗が 1 件以上ある（seed.sql）'
);

insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000000014a1', 'store-a-m2@example.test'),
  ('00000000-0000-0000-0000-0000000014b1', 'store-b-m2@example.test'),
  ('00000000-0000-0000-0000-0000000014c1', 'store-c-m2@example.test');

-- 既存の stores の店舗番号を使う（seed.sql が投入済み）
insert into public.store_profiles (store_number, user_id)
select store_number, u.id
  from (select store_number from public.stores order by store_number limit 1) s,
       (values ('00000000-0000-0000-0000-0000000014a1'::uuid),
               ('00000000-0000-0000-0000-0000000014b1'::uuid)) as u(id);

-- ---------------------------------------------------------------------------
-- 1. 権限の定義: 書き込み系は anon / authenticated ともに false
-- ---------------------------------------------------------------------------
select ok(
  not has_table_privilege(r.role_name, 'public.store_profiles', p.priv),
  r.role_name || ' に ' || p.priv || ' 権限が無い'
)
from (values ('anon'), ('authenticated')) as r(role_name),
     (values ('INSERT'), ('UPDATE'), ('DELETE'),
             ('TRUNCATE'), ('REFERENCES'), ('TRIGGER')) as p(priv);

select ok(
  has_table_privilege('authenticated', 'public.store_profiles', 'SELECT'),
  'authenticated の SELECT 権限は残っている'
);

-- 列単位の GRANT が残っていないこと（has_table_privilege はテーブル全体の権限しか見ないため）
-- テーブルへの REVOKE は同種の列権限も外す。手作業で列権限を足されても気づけるようにする番人
select ok(
  not has_any_column_privilege(r.role_name, 'public.store_profiles', p.priv),
  r.role_name || ' に ' || p.priv || ' の列権限が無い'
)
from (values ('anon'), ('authenticated')) as r(role_name),
     (values ('INSERT'), ('UPDATE'), ('REFERENCES')) as p(priv);

select ok(
  has_table_privilege(r.role_name, 'public.store_profiles', r.priv),
  r.role_name || ' の ' || r.priv || ' 権限は残っている（今回は変えない）'
)
from (values ('anon', 'SELECT'), ('service_role', 'SELECT'),
             ('service_role', 'UPDATE'), ('service_role', 'DELETE')) as r(role_name, priv);

select ok(
  (select relrowsecurity from pg_class
    where oid = 'public.store_profiles'::regclass),
  'RLS は有効のまま'
);

-- 意図: INSERT / UPDATE / DELETE / ALL のポリシーを足させない番人。
-- 正当な SELECT ポリシーを足すときは、この件数を直す（権限の REVOKE があっても、ポリシーは最小に保つ）。
select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'store_profiles'),
  1,
  'store_profiles のポリシーは 1 件だけ'
);

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'store_profiles' and cmd = 'SELECT'),
  1,
  'そのポリシーは SELECT 用'
);

-- ---------------------------------------------------------------------------
-- 2. anon: 書き込めない（権限不足 42501）
-- ---------------------------------------------------------------------------
set local role anon;

select throws_ok(
  $$ insert into public.store_profiles (store_number, user_id)
     select store_number, '00000000-0000-0000-0000-0000000014c1' from public.stores limit 1 $$,
  '42501', 'permission denied for table store_profiles', 'anon は INSERT できない'
);

select throws_ok(
  $$ update public.store_profiles set store_number = store_number $$,
  '42501', 'permission denied for table store_profiles', 'anon は UPDATE できない'
);

select throws_ok(
  $$ delete from public.store_profiles $$,
  '42501', 'permission denied for table store_profiles', 'anon は DELETE できない'
);

-- TRUNCATE は RLS の対象外。権限だけが守っている
select throws_ok(
  $$ truncate public.store_profiles $$,
  '42501', 'permission denied for table store_profiles', 'anon は TRUNCATE できない'
);

reset role;

-- ---------------------------------------------------------------------------
-- 3. authenticated: 書き込めない（権限不足 42501）。本人の行は読め、他人の行は見えない
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014a1","role":"authenticated"}', true);

select throws_ok(
  $$ insert into public.store_profiles (store_number, user_id)
     select store_number, '00000000-0000-0000-0000-0000000014a1' from public.stores limit 1 $$,
  '42501', 'permission denied for table store_profiles', 'authenticated は INSERT できない'
);

select throws_ok(
  $$ update public.store_profiles set store_number = store_number $$,
  '42501', 'permission denied for table store_profiles', 'authenticated は UPDATE できない'
);

select throws_ok(
  $$ delete from public.store_profiles $$,
  '42501', 'permission denied for table store_profiles', 'authenticated は DELETE できない'
);

select throws_ok(
  $$ truncate public.store_profiles $$,
  '42501', 'permission denied for table store_profiles', 'authenticated は TRUNCATE できない'
);

select is(
  (select count(*)::int from public.store_profiles
    where user_id = '00000000-0000-0000-0000-0000000014a1'),
  1,
  'authenticated は自分の行を SELECT できる'
);

select is(
  (select count(*)::int from public.store_profiles
    where user_id = '00000000-0000-0000-0000-0000000014b1'),
  0,
  'authenticated は他人の行が見えない'
);

reset role;

-- ---------------------------------------------------------------------------
-- 4. service_role は INSERT できる（createStoreAccount の経路が生きている）
-- ---------------------------------------------------------------------------
set local role service_role;

select lives_ok(
  $$ insert into public.store_profiles (store_number, user_id)
     select store_number, '00000000-0000-0000-0000-0000000014c1' from public.stores limit 1 $$,
  'service_role は INSERT できる'
);

reset role;

select * from finish();

rollback;
