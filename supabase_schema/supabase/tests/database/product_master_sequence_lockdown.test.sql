-- Issue #1258: 商品マスタ系のシーケンスに、anon / authenticated の権限が無いことのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261108100000_revoke_sequence_privileges_on_product_master.sql 適用後の状態そのままで通る
-- （一時の GRANT は足さない）。
--
-- 確認すること:
--   - 4 つのシーケンスとも、anon / authenticated に USAGE・SELECT・UPDATE の権限が無い
--   - nextval / setval は、anon / authenticated のどちらでも、権限で 42501 になる
--   - service_role は、商品マスタに INSERT できる（シーケンスの既定値 nextval が通る。管理用の経路が壊れていない）
--   - 商品マスタの SELECT は、anon / authenticated ともにできる（アプリが商品を読む）
begin;

create extension if not exists pgtap with schema extensions;

select plan(14);

-- 対象の 4 つのシーケンス
create temporary table t1258_sequences (name text primary key) on commit drop;
insert into t1258_sequences values
  ('categories_category_id_seq'), ('products_product_id_seq'),
  ('sizes_size_id_seq'), ('temperature_types_temperature_type_id_seq');

-- ---------------------------------------------------------------------------
-- 1. 権限の定義（4 シーケンス × 2 ロール × 3 種類。違反が 0 件）（2）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from t1258_sequences s
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['USAGE', 'SELECT', 'UPDATE']) p
    where has_sequence_privilege(r, format('public.%I', s.name), p)),
  0,
  '4 つのシーケンスとも、anon / authenticated に USAGE・SELECT・UPDATE の権限が無い'
);

select is(
  (select count(*)::int from t1258_sequences s
    where to_regclass(format('public.%I', s.name)) is not null),
  4,
  '対象の 4 つのシーケンスが存在する（名前の変更で、上の検査が空振りしない）'
);

-- ---------------------------------------------------------------------------
-- 2. 実際に呼ぶと、権限で拒否される（anon 3 + authenticated 3 = 6）
-- ---------------------------------------------------------------------------
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ select nextval('public.products_product_id_seq') $$,
  '42501', 'permission denied for sequence products_product_id_seq',
  'anon の nextval は権限で拒否される'
);

select throws_ok(
  $$ select setval('public.products_product_id_seq', 1) $$,
  '42501', 'permission denied for sequence products_product_id_seq',
  'anon の setval は権限で拒否される'
);

select throws_ok(
  $$ select last_value from public.products_product_id_seq $$,
  '42501', 'permission denied for sequence products_product_id_seq',
  'anon は、シーケンスの値を直接読めない'
);

reset role;
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014a1","role":"authenticated"}', true);

select throws_ok(
  $$ select nextval('public.sizes_size_id_seq') $$,
  '42501', 'permission denied for sequence sizes_size_id_seq',
  'authenticated の nextval は権限で拒否される'
);

select throws_ok(
  $$ select setval('public.categories_category_id_seq', 1) $$,
  '42501', 'permission denied for sequence categories_category_id_seq',
  'authenticated の setval は権限で拒否される'
);

select throws_ok(
  $$ select last_value from public.temperature_types_temperature_type_id_seq $$,
  '42501', 'permission denied for sequence temperature_types_temperature_type_id_seq',
  'authenticated は、シーケンスの値を直接読めない'
);

-- ---------------------------------------------------------------------------
-- 3. 読み取りは、これまでどおりできる（アプリが商品を読む）（2）
-- ---------------------------------------------------------------------------
select lives_ok(
  $$ select count(*) from public.products $$,
  'authenticated は商品マスタを SELECT できる'
);

reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select lives_ok(
  $$ select count(*) from public.products $$,
  'anon は商品マスタを SELECT できる'
);

-- ---------------------------------------------------------------------------
-- 4. 管理用の経路は壊れていない（service_role と所有者の INSERT で、シーケンスの既定値が通る）（4）
-- ---------------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', '', true);

select lives_ok(
  $$ insert into public.sizes (size_name) values ('テストサイズ 1258（所有者）') $$,
  '所有者は、シーケンスの既定値（nextval）を使って sizes に INSERT できる'
);

set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);

select lives_ok(
  $$ insert into public.sizes (size_name) values ('テストサイズ 1258') $$,
  'service_role は sizes に INSERT できる（シーケンスの権限が残っている）'
);

select lives_ok(
  $$ insert into public.products (product_name) values ('テスト商品 1258') $$,
  'service_role は products に INSERT できる'
);

reset role;
select ok(
  has_sequence_privilege('service_role', 'public.products_product_id_seq', 'USAGE'),
  'service_role の USAGE 権限は残っている'
);

select * from finish();

rollback;
