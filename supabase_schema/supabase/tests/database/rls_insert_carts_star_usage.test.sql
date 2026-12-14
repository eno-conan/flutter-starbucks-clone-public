-- Issue #977 / #978 / #1249: carts の INSERT が本人の行に限られること、star_usage には直接 INSERT できないことのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261011120000_tighten_insert_rls_for_carts_and_star_usage.sql（carts）と
-- 20261105120000_server_side_star_grant_and_lock_down_star_writes.sql（star_usage の INSERT を閉じる）が適用済みであること。
begin;

create extension if not exists pgtap with schema extensions;

select plan(12);

-- テスト用の利用者2人（A, B）
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000000000a1', 'rls-a@example.test'),
  ('00000000-0000-0000-0000-0000000000b1', 'rls-b@example.test');

-- ---------------------------------------------------------------------------
-- 1. ポリシーの定義（INSERT は1つだけ・authenticated のみ・無条件で許可しない）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'carts' and cmd = 'INSERT'),
  1,
  'carts の INSERT ポリシーは1つだけ'
);

select is(
  (select roles::text from pg_policies
    where schemaname = 'public' and tablename = 'carts' and cmd = 'INSERT'),
  '{authenticated}',
  'carts の INSERT ポリシーは authenticated のみ（anon を含まない）'
);

select isnt(
  (select with_check from pg_policies
    where schemaname = 'public' and tablename = 'carts' and cmd = 'INSERT'),
  'true',
  'carts の INSERT ポリシーは無条件（true）で許可しない'
);

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'star_usage' and cmd in ('INSERT', 'ALL')),
  0,
  'star_usage に INSERT（または ALL）のポリシーが無い（#1249: 書き込みは RPC use_star_points だけ）'
);

select ok(
  not has_table_privilege('authenticated', 'public.star_usage', 'INSERT'),
  'authenticated に star_usage の INSERT 権限が無い'
);

select ok(
  not has_table_privilege('anon', 'public.star_usage', 'INSERT'),
  'anon に star_usage の INSERT 権限が無い'
);

-- ---------------------------------------------------------------------------
-- 2. ログインしていない呼び出し（anon）は、他人のカート・履歴を作れない
-- ---------------------------------------------------------------------------
set local role anon;

select throws_ok(
  $$ insert into public.carts (user_id, store_number)
     values ('00000000-0000-0000-0000-0000000000b1', '0001') $$,
  '42501',
  null,
  'anon は他人の user_id でカートを作れない'
);

select throws_ok(
  $$ insert into public.star_usage (user_id, exchange_item_id, point_used)
     values ('00000000-0000-0000-0000-0000000000b1', 1, 1) $$,
  '42501',
  null,
  'anon は他人の user_id でスター利用履歴を作れない'
);

reset role;

-- ---------------------------------------------------------------------------
-- 3. 利用者 A でログイン: 他人（B）の行は作れず、自分の行は RLS に拒否されない
--    自分の行は、外部キー（店舗・交換商品が無い等）で失敗しても RLS の拒否ではないので
--    foreign_key_violation だけは許容する。RLS に拒否されたら insufficient_privilege(42501) で失敗する。
-- ---------------------------------------------------------------------------
select set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}',
  true
);
set local role authenticated;

select throws_ok(
  $$ insert into public.carts (user_id, store_number)
     values ('00000000-0000-0000-0000-0000000000b1', '0001') $$,
  '42501',
  null,
  'authenticated は他人（B）の user_id でカートを作れない'
);

select throws_ok(
  $$ insert into public.star_usage (user_id, exchange_item_id, point_used)
     values ('00000000-0000-0000-0000-0000000000b1', 1, 1) $$,
  '42501',
  null,
  'authenticated は他人（B）の user_id でスター利用履歴を作れない'
);

select lives_ok(
  $$ do $do$
     begin
       insert into public.carts (user_id, store_number)
       values ('00000000-0000-0000-0000-0000000000a1', '0001');
     exception when foreign_key_violation then
       null;
     end
     $do$ $$,
  'authenticated は自分のカートの作成を RLS に拒否されない'
);

select throws_ok(
  $$ insert into public.star_usage (user_id, exchange_item_id, point_used)
     values ('00000000-0000-0000-0000-0000000000a1', 1, 1) $$,
  '42501',
  null,
  'authenticated は自分の user_id でも star_usage に直接 INSERT できない（権限で 42501）'
);

reset role;

select * from finish();

rollback;
