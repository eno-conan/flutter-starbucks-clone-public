-- Issue #1296: carts_detail・poc_realtime の INSERT が本人の行に限られることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261115100000_tighten_insert_rls_for_carts_detail_and_poc_realtime.sql が適用済みであること。
-- 権限（GRANT）の取り消しは次のマイグレーション（20261115110000）の範囲で、ここでは RLS だけを確かめる。
begin;

create extension if not exists pgtap with schema extensions;

select plan(12);

-- テスト用の利用者2人（A, B）。どちらもカートを持つ（carts_detail.user_id は carts(user_id) を参照する。20260820020409）
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000000012a1', 'rls-1296-a@example.test'),
  ('00000000-0000-0000-0000-0000000012b1', 'rls-1296-b@example.test');

insert into public.carts (user_id, store_number)
values
  ('00000000-0000-0000-0000-0000000012a1', (select store_number from public.stores order by store_number limit 1)),
  ('00000000-0000-0000-0000-0000000012b1', (select store_number from public.stores order by store_number limit 1));

-- carts_detail の外部キー先（商品・サイズ・温度）。rollback で消える
insert into public.sizes (size_name) values ('テストサイズ 1296');
insert into public.temperature_types (type_name) values ('テスト温度 1296');
insert into public.products (product_name) values ('テスト商品 1296');

-- ---------------------------------------------------------------------------
-- 1. ポリシーの定義（INSERT は 1 つだけ・authenticated のみ・無条件で許可しない）（6）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'carts_detail' and cmd in ('INSERT', 'ALL')),
  1,
  'carts_detail の INSERT（または ALL）ポリシーは 1 つだけ'
);

select is(
  (select roles::text from pg_policies
    where schemaname = 'public' and tablename = 'carts_detail' and cmd in ('INSERT', 'ALL')),
  '{authenticated}',
  'carts_detail の INSERT ポリシーは authenticated のみ（anon・public を含まない）'
);

select isnt(
  (select with_check from pg_policies
    where schemaname = 'public' and tablename = 'carts_detail' and cmd in ('INSERT', 'ALL')),
  'true',
  'carts_detail の INSERT ポリシーは無条件（true）で許可しない'
);

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'poc_realtime' and cmd in ('INSERT', 'ALL')),
  1,
  'poc_realtime の INSERT（または ALL）ポリシーは 1 つだけ'
);

select is(
  (select roles::text from pg_policies
    where schemaname = 'public' and tablename = 'poc_realtime' and cmd in ('INSERT', 'ALL')),
  '{authenticated}',
  'poc_realtime の INSERT ポリシーは authenticated のみ（public を含まない）'
);

select isnt(
  (select with_check from pg_policies
    where schemaname = 'public' and tablename = 'poc_realtime' and cmd in ('INSERT', 'ALL')),
  'true',
  'poc_realtime の INSERT ポリシーは無条件（true）で許可しない'
);

-- ---------------------------------------------------------------------------
-- 2. ログインしていない呼び出し（anon）は、他人の user_id で作れない（2）
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;

select throws_ok(
  $$ insert into public.carts_detail
       (user_id, item_index, product_id, temperature_type_id, size_id, count, subtotal_without_tax)
     values (
       '00000000-0000-0000-0000-0000000012b1', 1,
       (select product_id from public.products where product_name = 'テスト商品 1296'),
       (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1296'),
       (select size_id from public.sizes where size_name = 'テストサイズ 1296'),
       1, 300) $$,
  '42501',
  null,
  'anon は他人（B）の user_id で carts_detail を作れない'
);

select throws_ok(
  $$ insert into public.poc_realtime (user_id)
     values ('00000000-0000-0000-0000-0000000012b1') $$,
  '42501',
  null,
  'anon は他人（B）の user_id で poc_realtime を作れない'
);

reset role;

-- ---------------------------------------------------------------------------
-- 3. 利用者 A でログイン: 他人（B）の行は作れず、自分の行は作れる（4）
--    B は carts の行を持つので、外部キーでは止まらない。拒否されるのは RLS（42501）だけが理由。
-- ---------------------------------------------------------------------------
select set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012a1","role":"authenticated"}',
  true
);
set local role authenticated;

select throws_ok(
  $$ insert into public.carts_detail
       (user_id, item_index, product_id, temperature_type_id, size_id, count, subtotal_without_tax)
     values (
       '00000000-0000-0000-0000-0000000012b1', 1,
       (select product_id from public.products where product_name = 'テスト商品 1296'),
       (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1296'),
       (select size_id from public.sizes where size_name = 'テストサイズ 1296'),
       1, 300) $$,
  '42501',
  null,
  'authenticated は他人（B）の user_id で carts_detail を作れない（B が carts の行を持っていても）'
);

select lives_ok(
  $$ insert into public.carts_detail
       (user_id, item_index, product_id, temperature_type_id, size_id, count, subtotal_without_tax)
     values (
       '00000000-0000-0000-0000-0000000012a1', 1,
       (select product_id from public.products where product_name = 'テスト商品 1296'),
       (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1296'),
       (select size_id from public.sizes where size_name = 'テストサイズ 1296'),
       1, 300) $$,
  'authenticated は自分の user_id で carts_detail を作れる'
);

select throws_ok(
  $$ insert into public.poc_realtime (user_id)
     values ('00000000-0000-0000-0000-0000000012b1') $$,
  '42501',
  null,
  'authenticated は他人（B）の user_id で poc_realtime を作れない'
);

select lives_ok(
  $$ insert into public.poc_realtime (user_id)
     values ('00000000-0000-0000-0000-0000000012a1') $$,
  'authenticated は自分の user_id で poc_realtime を作れる'
);

reset role;

select * from finish();

rollback;
