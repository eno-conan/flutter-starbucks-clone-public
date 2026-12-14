-- Issue #1382（#1239 の候補 5）: archive_old_orders / archive_old_star_usage の保持月数の検査
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261203110000_validate_archive_retention_months.sql 以降で通る。
--
-- 確認するのは、保持月数が NULL・0・負の値のときに拒否されて（22023）古い行が消えないこと、
-- 正の値（18）ではこれまでどおり古い行がアーカイブへ移ること、権限が変わっていないこと。
-- 「検査が無いと、0 で全件が消える」ことを確かめるため、古い（24 か月前）注文と star_usage を用意する。
begin;

create extension if not exists pgtap with schema extensions;

select plan(19);

-- テストデータ（rollback で消える）
insert into auth.users (id, email)
values ('00000000-0000-0000-0000-0000000013c1', 'archive-1382@example.test');

insert into public.prefectures (name) values ('テスト県 1382');

insert into public.stores (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude)
values
  ('T981', 'テスト店 1382', (select id from public.prefectures where name = 'テスト県 1382'),
   'テスト住所', '2020-01-01', 35.0, 139.0);

insert into public.temperature_types (type_name) values ('テスト温度 1382');
insert into public.sizes (size_name) values ('テストサイズ 1382');
insert into public.products (product_name) values ('テスト商品 1382');

-- 24 か月前の注文と明細（保持期間 18 か月より古い）。superuser で入れる
insert into public.orders
  (order_id, user_id, order_type, pickup_number, price_without_tax, price_with_tax,
   payment_method, tax_rate, store_number, usage, provided_status, created_at)
values
  ('T1382-OLD', '00000000-0000-0000-0000-0000000013c1', 1, '9810', 100, 110, 'test', 10, 'T981', 1, 'provided',
   now() - interval '24 months');

insert into public.orders_detail
  (order_id, user_id, product_id, temperature_type_id, size_id, count,
   subtotal_without_tax, product_name, unit_price_without_tax)
values
  ('T1382-OLD', '00000000-0000-0000-0000-0000000013c1',
   (select product_id from public.products where product_name = 'テスト商品 1382'),
   (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1382'),
   (select size_id from public.sizes where size_name = 'テストサイズ 1382'),
   1, 100, 'テスト商品 1382', 100);

-- 24 か月前の star_usage（order_id は NULL。交換商品を 1 つ用意する）
insert into public.star_rewards_exchange_items (short_name, name, points)
values ('テスト交換 1382', 'テスト交換商品 1382', 15);

insert into public.star_usage (user_id, order_id, exchange_item_id, point_used, created_at)
values (
  '00000000-0000-0000-0000-0000000013c1', null,
  (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1382'),
  15, now() - interval '24 months');

-- ---------------------------------------------------------------------------
-- 1. 0・負の値・NULL は拒否され（22023）、古い行は消えない（archive_old_orders）（6）
-- ---------------------------------------------------------------------------
select throws_ok(
  $$ select public.archive_old_orders(0) $$,
  '22023', null,
  'archive_old_orders(0) は 22023 で拒否される'
);

select throws_ok(
  $$ select public.archive_old_orders(-1) $$,
  '22023', null,
  'archive_old_orders(-1) は 22023 で拒否される'
);

select throws_ok(
  $$ select public.archive_old_orders(null) $$,
  '22023', null,
  'archive_old_orders(NULL) は 22023 で拒否される'
);

select is(
  (select count(*)::int from public.orders where order_id = 'T1382-OLD')
  + (select count(*)::int from public.orders_detail where order_id = 'T1382-OLD'),
  2,
  '拒否のあとも、古い注文と明細は orders / orders_detail に残っている'
);

select is(
  (select count(*)::int from public.orders_archive where order_id = 'T1382-OLD'),
  0,
  '拒否のあとも、古い注文は orders_archive に移っていない'
);

select throws_ok(
  $$ select public.archive_old_orders(0) $$,
  '22023',
  '保持月数（p_retention_months）は 1 以上の整数で指定してください（指定値: 0）',
  '拒否の文言に、指定値が入る'
);

-- ---------------------------------------------------------------------------
-- 2. 0・負の値・NULL は拒否され（22023）、古い行は消えない（archive_old_star_usage）（5）
-- ---------------------------------------------------------------------------
select throws_ok(
  $$ select public.archive_old_star_usage(0) $$,
  '22023', null,
  'archive_old_star_usage(0) は 22023 で拒否される'
);

select throws_ok(
  $$ select public.archive_old_star_usage(-1) $$,
  '22023', null,
  'archive_old_star_usage(-1) は 22023 で拒否される'
);

select throws_ok(
  $$ select public.archive_old_star_usage(null) $$,
  '22023', null,
  'archive_old_star_usage(NULL) は 22023 で拒否される'
);

select is(
  (select count(*)::int from public.star_usage
    where user_id = '00000000-0000-0000-0000-0000000013c1'),
  1,
  '拒否のあとも、古い star_usage は残っている'
);

select is(
  (select count(*)::int from public.star_usage_archive
    where user_id = '00000000-0000-0000-0000-0000000013c1'),
  0,
  '拒否のあとも、古い star_usage は star_usage_archive に移っていない'
);

-- 巨大な値は、cutoff の計算（NOW() - interval）が timestamp out of range（22008）になり、何も消えない
select throws_ok(
  $$ select public.archive_old_orders(2147483647) $$,
  '22008', null,
  'archive_old_orders(2147483647) は 22008 で失敗し、全件を対象にしない'
);

select throws_ok(
  $$ select public.archive_old_star_usage(2147483647) $$,
  '22008', null,
  'archive_old_star_usage(2147483647) は 22008 で失敗し、全件を対象にしない'
);

-- ---------------------------------------------------------------------------
-- 3. 正の値（18）では、これまでどおり古い行がアーカイブへ移る（4）
-- ---------------------------------------------------------------------------
select lives_ok(
  $$ select public.archive_old_orders(18) $$,
  'archive_old_orders(18) は実行できる'
);

select is(
  (select count(*)::int from public.orders_archive where order_id = 'T1382-OLD'),
  1,
  'archive_old_orders(18) で、古い注文が orders_archive に移る'
);

select lives_ok(
  $$ select public.archive_old_star_usage(18) $$,
  'archive_old_star_usage(18) は実行できる'
);

select is(
  (select count(*)::int from public.star_usage_archive
    where user_id = '00000000-0000-0000-0000-0000000013c1'),
  1,
  'archive_old_star_usage(18) で、古い star_usage が star_usage_archive に移る'
);

-- ---------------------------------------------------------------------------
-- 4. 権限は変わっていない: anon・authenticated・PUBLIC に EXECUTE が無く、service_role にある（2）
-- ---------------------------------------------------------------------------
select ok(
  not exists (
    select 1
      from unnest(array['public.archive_old_orders(integer)', 'public.archive_old_star_usage(integer)']) as f(sig)
     where has_function_privilege('anon', f.sig, 'EXECUTE')
        or has_function_privilege('authenticated', f.sig, 'EXECUTE')
        or exists (
          select 1
            from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) as a
           where p.oid = f.sig::regprocedure and a.grantee = 0 and a.privilege_type = 'EXECUTE'
        )
  ),
  '2 関数とも、anon・authenticated・PUBLIC に EXECUTE が無い'
);

select ok(
  not exists (
    select 1
      from unnest(array['public.archive_old_orders(integer)', 'public.archive_old_star_usage(integer)']) as f(sig)
     where not has_function_privilege('service_role', f.sig, 'EXECUTE')
  ),
  '2 関数とも、service_role に EXECUTE がある'
);

select * from finish();

rollback;
