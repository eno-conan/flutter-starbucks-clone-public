-- Issue #1249: star_acquisitions・star_aggregations・star_usage の直接の書き込みが閉じていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261105120000_server_side_star_grant_and_lock_down_star_writes.sql 適用後の状態そのままで通る
-- （一時の GRANT・ポリシーは足さない）。
--
-- 確認すること:
--   - 3 テーブルに、INSERT・UPDATE・DELETE・ALL のポリシーが無い
--   - anon / authenticated に、書き込み系の権限が、テーブル単位・列単位とも無い。SELECT はある
--   - アーカイブ 2 テーブルには、anon / authenticated のどの権限も無い。service_role の権限は残る。RLS は有効
--   - REST 相当（set local role）の直接の INSERT・UPDATE・DELETE・TRUNCATE は、権限で 42501
--   - authenticated は自分の行を SELECT でき、他人の行は見えない。anon は何も見えない
begin;

create extension if not exists pgtap with schema extensions;

select plan(35);

-- テストデータ（rollback で消える）: A と B それぞれの行
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000001249f1', 'lock-a-1249@example.test'),
  ('00000000-0000-0000-0000-0000001249f2', 'lock-b-1249@example.test');

insert into public.prefectures (name) values ('テスト県 1249 ロック');

insert into public.stores (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude)
values
  ('T982', 'テスト店 1249 ロック', (select id from public.prefectures where name = 'テスト県 1249 ロック'),
   'テスト住所', '2020-01-01', 35.0, 139.0);

insert into public.orders
  (order_id, user_id, order_type, pickup_number, price_without_tax, price_with_tax,
   payment_method, tax_rate, store_number, usage, provided_status)
values
  ('T1249L-A', '00000000-0000-0000-0000-0000001249f1', 1, '9821', 100, 110, 'test', 10, 'T982', 1, 'pending'),
  ('T1249L-B', '00000000-0000-0000-0000-0000001249f2', 1, '9822', 100, 110, 'test', 10, 'T982', 1, 'pending');

insert into public.star_rewards_exchange_items (short_name, name, points)
values ('テスト交換 1249L', 'テスト交換商品 1249L', 1);

insert into public.star_acquisitions (user_id, order_id, category, acquired_points)
values
  ('00000000-0000-0000-0000-0000001249f1', 'T1249L-A', 2, 1.8),
  ('00000000-0000-0000-0000-0000001249f2', 'T1249L-B', 2, 1.8);

insert into public.star_aggregations (user_id, target_year_month, total_points, expiration_datetime)
values
  ('00000000-0000-0000-0000-0000001249f1', '202401', 5, now()),
  ('00000000-0000-0000-0000-0000001249f2', '202401', 8, now());

insert into public.star_usage (user_id, exchange_item_id, point_used)
values
  ('00000000-0000-0000-0000-0000001249f1',
   (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1249L'), 1),
  ('00000000-0000-0000-0000-0000001249f2',
   (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1249L'), 1);

-- ---------------------------------------------------------------------------
-- 1. ポリシー（4）
-- ---------------------------------------------------------------------------
select ok(
  not exists (select 1 from pg_policies
               where schemaname = 'public' and tablename = 'star_acquisitions'
                 and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')),
  'star_acquisitions に書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが無い'
);

select ok(
  not exists (select 1 from pg_policies
               where schemaname = 'public' and tablename = 'star_aggregations'
                 and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')),
  'star_aggregations に書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが無い'
);

select ok(
  not exists (select 1 from pg_policies
               where schemaname = 'public' and tablename = 'star_usage'
                 and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')),
  'star_usage に書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが無い'
);

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public'
      and tablename in ('star_acquisitions', 'star_aggregations', 'star_usage')
      and cmd = 'SELECT'),
  3,
  '3 テーブルとも SELECT のポリシーが 1 つずつある'
);

-- ---------------------------------------------------------------------------
-- 2. 権限（テーブル単位 3・列単位 1・SELECT 1・アーカイブ 1・service_role 1・RLS 1 = 8）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege(r, 'public.star_acquisitions', p)),
  0, 'star_acquisitions: anon / authenticated に書き込み系の権限が無い'
);

select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege(r, 'public.star_aggregations', p)),
  0, 'star_aggregations: anon / authenticated に書き込み系の権限が無い'
);

select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege(r, 'public.star_usage', p)),
  0, 'star_usage: anon / authenticated に書き込み系の権限が無い'
);

select is(
  (select count(*)::int
     from (values ('star_acquisitions'), ('star_aggregations'), ('star_usage')) t(name)
    cross join pg_attribute a
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'REFERENCES']) p
    where a.attrelid = format('public.%I', t.name)::regclass and a.attnum > 0 and not a.attisdropped
      and has_column_privilege(r, format('public.%I', t.name), a.attname, p)),
  0, '3 テーブルとも、anon / authenticated に列単位の書き込み系の権限が無い'
);

select is(
  (select count(*)::int
     from (values ('star_acquisitions'), ('star_aggregations'), ('star_usage')) t(name)
    cross join unnest(array['anon', 'authenticated']) r
    where not has_table_privilege(r, format('public.%I', t.name), 'SELECT')),
  0, '3 テーブルとも、anon / authenticated の SELECT 権限は残っている'
);

select is(
  (select count(*)::int
     from (values ('star_acquisitions_archive'), ('star_usage_archive')) t(name)
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege(r, format('public.%I', t.name), p)),
  0, 'アーカイブ 2 テーブルに anon / authenticated のどの権限も無い'
);

select is(
  (select count(*)::int
     from (values ('star_acquisitions'), ('star_aggregations'), ('star_usage')) t(name)
    cross join unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where not has_table_privilege('service_role', format('public.%I', t.name), p)),
  0, '3 テーブルとも、service_role は SELECT・INSERT・UPDATE・DELETE できる'
);

select is(
  (select count(*)::int
     from (values ('star_acquisitions'), ('star_aggregations'), ('star_usage'),
                  ('star_acquisitions_archive'), ('star_usage_archive')) t(name)
     join pg_class c on c.oid = format('public.%I', t.name)::regclass
    where not c.relrowsecurity),
  0, '5 テーブルとも RLS が有効'
);

-- ---------------------------------------------------------------------------
-- 3. authenticated（A）: 直接の書き込みは権限で 42501（12）
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001249f1","role":"authenticated"}', true);
set local role authenticated;

select throws_ok(
  $$ insert into public.star_acquisitions (user_id, order_id, category, acquired_points)
     values ('00000000-0000-0000-0000-0000001249f1', 'T1249L-A', 1, 99999) $$,
  '42501', 'permission denied for table star_acquisitions',
  'authenticated の star_acquisitions への直接 INSERT は権限で拒否される'
);

select throws_ok(
  $$ update public.star_acquisitions set acquired_points = 99999 $$,
  '42501', 'permission denied for table star_acquisitions',
  'authenticated の star_acquisitions への直接 UPDATE は権限で拒否される'
);

select throws_ok(
  $$ delete from public.star_acquisitions $$,
  '42501', 'permission denied for table star_acquisitions',
  'authenticated の star_acquisitions への直接 DELETE は権限で拒否される'
);

select throws_ok(
  $$ truncate public.star_acquisitions $$,
  '42501', 'permission denied for table star_acquisitions',
  'authenticated の star_acquisitions への TRUNCATE は権限で拒否される'
);

select throws_ok(
  $$ insert into public.star_aggregations (user_id, target_year_month, total_points)
     values ('00000000-0000-0000-0000-0000001249f1', '202402', 99999) $$,
  '42501', 'permission denied for table star_aggregations',
  'authenticated の star_aggregations への直接 INSERT は権限で拒否される'
);

select throws_ok(
  $$ update public.star_aggregations set total_points = 99999
      where user_id = '00000000-0000-0000-0000-0000001249f1' $$,
  '42501', 'permission denied for table star_aggregations',
  'authenticated の star_aggregations への直接 UPDATE（自分の残高）は権限で拒否される'
);

select throws_ok(
  $$ delete from public.star_aggregations $$,
  '42501', 'permission denied for table star_aggregations',
  'authenticated の star_aggregations への直接 DELETE は権限で拒否される'
);

select throws_ok(
  $$ truncate public.star_aggregations $$,
  '42501', 'permission denied for table star_aggregations',
  'authenticated の star_aggregations への TRUNCATE は権限で拒否される'
);

select throws_ok(
  $$ insert into public.star_usage (user_id, exchange_item_id, point_used)
     values ('00000000-0000-0000-0000-0000001249f1', 1, 1) $$,
  '42501', 'permission denied for table star_usage',
  'authenticated の star_usage への直接 INSERT（自分の行）は権限で拒否される'
);

select throws_ok(
  $$ update public.star_usage set point_used = 0 $$,
  '42501', 'permission denied for table star_usage',
  'authenticated の star_usage への直接 UPDATE は権限で拒否される'
);

select throws_ok(
  $$ delete from public.star_usage $$,
  '42501', 'permission denied for table star_usage',
  'authenticated の star_usage への直接 DELETE は権限で拒否される'
);

select throws_ok(
  $$ truncate public.star_usage $$,
  '42501', 'permission denied for table star_usage',
  'authenticated の star_usage への TRUNCATE は権限で拒否される'
);

-- ---------------------------------------------------------------------------
-- 4. authenticated（A）: 自分の行は SELECT でき、他人の行は見えない（6）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int from public.star_acquisitions
    where user_id = '00000000-0000-0000-0000-0000001249f1'),
  1, 'authenticated は自分の star_acquisitions を SELECT できる'
);

select is(
  (select count(*)::int from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249f1'),
  1, 'authenticated は自分の star_aggregations を SELECT できる'
);

select is(
  (select count(*)::int from public.star_usage
    where user_id = '00000000-0000-0000-0000-0000001249f1'),
  1, 'authenticated は自分の star_usage を SELECT できる'
);

select is(
  (select count(*)::int from public.star_acquisitions
    where user_id = '00000000-0000-0000-0000-0000001249f2'),
  0, 'authenticated は他人の star_acquisitions が見えない'
);

select is(
  (select count(*)::int from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249f2'),
  0, 'authenticated は他人の star_aggregations が見えない'
);

select is(
  (select count(*)::int from public.star_usage
    where user_id = '00000000-0000-0000-0000-0000001249f2'),
  0, 'authenticated は他人の star_usage が見えない'
);

reset role;

-- ---------------------------------------------------------------------------
-- 5. anon: 直接の書き込みは権限で 42501（3）。何も見えない（1）。値は変わっていない（1）
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;

select throws_ok(
  $$ insert into public.star_acquisitions (user_id, order_id, category, acquired_points)
     values ('00000000-0000-0000-0000-0000001249f1', 'T1249L-A', 1, 99999) $$,
  '42501', 'permission denied for table star_acquisitions',
  'anon の star_acquisitions への直接 INSERT は権限で拒否される'
);

select throws_ok(
  $$ update public.star_aggregations set total_points = 99999 $$,
  '42501', 'permission denied for table star_aggregations',
  'anon の star_aggregations への直接 UPDATE は権限で拒否される'
);

select throws_ok(
  $$ delete from public.star_usage $$,
  '42501', 'permission denied for table star_usage',
  'anon の star_usage への直接 DELETE は権限で拒否される'
);

select is(
  (select count(*)::int from public.star_aggregations),
  0, 'anon は star_aggregations の行が見えない（ポリシーは authenticated のみ）'
);

reset role;

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249f1' and target_year_month = '202401'),
  5.0, '拒否された書き込みのあとも、残高は変わっていない'
);

select * from finish();

rollback;
