-- Issue #1251: 商品マスタ系の 6 テーブルに、anon / authenticated の書き込み権限が無いことのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261105110000_revoke_write_on_product_master_tables.sql 適用後の状態そのままで通る
-- （一時の GRANT・ポリシーは足さない）。
--
-- 確認すること:
--   - 6 テーブルとも、anon / authenticated に、INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES の権限が無い
--   - 6 テーブルとも、anon / authenticated が SELECT できる（アプリが商品を読む）
--   - service_role は、SELECT・INSERT・UPDATE・DELETE できる（管理用）
--   - RLS が有効で、SELECT 以外のポリシーが無い
--   - REST 相当（set local role）の直接の書き込みは、権限で 42501（permission denied for table ...）になる。
--     価格（product_sizes.price）は変わらない
--   - 読み取りは、anon / authenticated ともにできる
--   - REFERENCES 権限を外したあとも、authenticated は carts_detail に挿入できる（外部キーの検査は通る）
begin;

create extension if not exists pgtap with schema extensions;

select plan(23);

-- 対象の 6 テーブル
create temporary table t1251_tables (name text primary key) on commit drop;
insert into t1251_tables values
  ('categories'), ('product_sizes'), ('product_temperature_types'),
  ('products'), ('sizes'), ('temperature_types');

-- テストデータ（rollback で消える）: 価格の改ざんが起きないことを確かめるための行
insert into public.sizes (size_name) values ('テストサイズ 1251');
insert into public.temperature_types (type_name) values ('テスト温度 1251');
insert into auth.users (id, email)
values ('00000000-0000-0000-0000-0000000014f1', 'cart-1251@example.test');

-- carts_detail.user_id は carts(user_id) を参照する（20260820020409）。店舗は seed のものを使う
insert into public.carts (user_id, store_number)
values (
  '00000000-0000-0000-0000-0000000014f1',
  (select store_number from public.stores order by store_number limit 1));
insert into public.products (product_name) values ('テスト商品 1251');
insert into public.product_sizes (product_id, size_id, price)
values (
  (select product_id from public.products where product_name = 'テスト商品 1251'),
  (select size_id from public.sizes where size_name = 'テストサイズ 1251'),
  300);

-- ---------------------------------------------------------------------------
-- 1. 権限（6 テーブル × 2 ロール × 書き込み系 6 種類。違反が 0 件）（6）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from t1251_tables t
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where t.name = 'categories' and has_table_privilege(r, format('public.%I', t.name), p)),
  0, 'categories: anon / authenticated に書き込み系の権限が無い'
);

select is(
  (select count(*)::int
     from t1251_tables t
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where t.name = 'product_sizes' and has_table_privilege(r, format('public.%I', t.name), p)),
  0, 'product_sizes: anon / authenticated に書き込み系の権限が無い（注文の価格の根拠）'
);

select is(
  (select count(*)::int
     from t1251_tables t
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where t.name = 'product_temperature_types' and has_table_privilege(r, format('public.%I', t.name), p)),
  0, 'product_temperature_types: anon / authenticated に書き込み系の権限が無い'
);

select is(
  (select count(*)::int
     from t1251_tables t
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where t.name = 'products' and has_table_privilege(r, format('public.%I', t.name), p)),
  0, 'products: anon / authenticated に書き込み系の権限が無い'
);

select is(
  (select count(*)::int
     from t1251_tables t
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where t.name = 'sizes' and has_table_privilege(r, format('public.%I', t.name), p)),
  0, 'sizes: anon / authenticated に書き込み系の権限が無い'
);

select is(
  (select count(*)::int
     from t1251_tables t
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where t.name = 'temperature_types' and has_table_privilege(r, format('public.%I', t.name), p)),
  0, 'temperature_types: anon / authenticated に書き込み系の権限が無い'
);

-- ---------------------------------------------------------------------------
-- 2. 残るべき権限と、RLS（4）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from t1251_tables t
    cross join unnest(array['anon', 'authenticated']) r
    where not has_table_privilege(r, format('public.%I', t.name), 'SELECT')),
  0, '6 テーブルとも、anon / authenticated が SELECT できる（アプリが商品を読む）'
);

select is(
  (select count(*)::int
     from t1251_tables t
    cross join unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where not has_table_privilege('service_role', format('public.%I', t.name), p)),
  0, '6 テーブルとも、service_role は SELECT・INSERT・UPDATE・DELETE できる（管理用の権限は残る）'
);

select is(
  (select count(*)::int
     from t1251_tables t
     join pg_class c on c.oid = format('public.%I', t.name)::regclass
    where not c.relrowsecurity),
  0, '6 テーブルとも RLS が有効'
);

select is(
  (select count(*)::int
     from pg_policies p
     join t1251_tables t on t.name = p.tablename
    where p.schemaname = 'public' and p.cmd <> 'SELECT'),
  0, '6 テーブルに SELECT 以外のポリシーが無い（権限と RLS の 2 層で守る）'
);

-- ---------------------------------------------------------------------------
-- 3. authenticated の直接の書き込みは、権限で 42501（5）+ 読み取りができる（1）+ 外部キーの検査が通る（1）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014f1","role":"authenticated"}', true);

select throws_ok(
  $$ update public.product_sizes set price = 1 $$,
  '42501', 'permission denied for table product_sizes',
  'authenticated の product_sizes への UPDATE（価格の書き換え）は権限で拒否される'
);

select throws_ok(
  $$ insert into public.product_sizes (product_id, size_id, price) values (1, 999999, 1) $$,
  '42501', 'permission denied for table product_sizes',
  'authenticated の product_sizes への INSERT は権限で拒否される'
);

select throws_ok(
  $$ delete from public.product_sizes $$,
  '42501', 'permission denied for table product_sizes',
  'authenticated の product_sizes への DELETE は権限で拒否される'
);

select throws_ok(
  $$ truncate public.product_sizes $$,
  '42501', 'permission denied for table product_sizes',
  'authenticated の product_sizes への TRUNCATE は権限で拒否される'
);

select throws_ok(
  $$ insert into public.products (product_name) values ('不正な商品') $$,
  '42501', 'permission denied for table products',
  'authenticated の products への INSERT は権限で拒否される'
);

select lives_ok(
  $$ select count(*) from public.product_sizes $$,
  'authenticated は product_sizes を読める'
);

-- REVOKE 後も、外部キーの検査は通る（検査は参照先の所有者の権限で動くので、マスタの REFERENCES 権限は要らない）
select lives_ok(
  $$ insert into public.carts_detail
       (user_id, item_index, product_id, temperature_type_id, size_id, count, subtotal_without_tax)
     values (
       '00000000-0000-0000-0000-0000000014f1', 1,
       (select product_id from public.products where product_name = 'テスト商品 1251'),
       (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1251'),
       (select size_id from public.sizes where size_name = 'テストサイズ 1251'),
       1, 300) $$,
  'authenticated は carts_detail に挿入できる（商品・サイズ・温度への外部キーの検査が通る）'
);

-- ---------------------------------------------------------------------------
-- 4. anon の直接の書き込みは、権限で 42501（4）+ 読み取りができる（1）
-- ---------------------------------------------------------------------------
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ update public.product_sizes set price = 1 $$,
  '42501', 'permission denied for table product_sizes',
  'anon の product_sizes への UPDATE（価格の書き換え）は権限で拒否される'
);

select throws_ok(
  $$ insert into public.product_sizes (product_id, size_id, price) values (1, 999999, 1) $$,
  '42501', 'permission denied for table product_sizes',
  'anon の product_sizes への INSERT は権限で拒否される'
);

select throws_ok(
  $$ delete from public.product_sizes $$,
  '42501', 'permission denied for table product_sizes',
  'anon の product_sizes への DELETE は権限で拒否される'
);

select throws_ok(
  $$ truncate public.product_sizes $$,
  '42501', 'permission denied for table product_sizes',
  'anon の product_sizes への TRUNCATE は権限で拒否される'
);

select lives_ok(
  $$ select count(*) from public.products $$,
  'anon は products を読める'
);

-- ---------------------------------------------------------------------------
-- 5. 価格は変わっていない（superuser で確認）（1）
-- ---------------------------------------------------------------------------
reset role;

select is(
  (select ps.price from public.product_sizes ps
    where ps.product_id = (select product_id from public.products where product_name = 'テスト商品 1251')),
  300,
  '拒否された書き込みのあとも、価格は 300 のまま'
);

select * from finish();
rollback;
