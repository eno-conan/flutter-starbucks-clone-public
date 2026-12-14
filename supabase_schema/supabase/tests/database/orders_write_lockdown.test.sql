-- Issue #1214（段階 A）: orders / orders_detail の書き込みが RPC だけになっていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261102150000_lock_down_orders_writes.sql 適用後の状態そのままで通る
-- （一時の GRANT・ポリシーは足さない。seed.sql にも依存しない）。
--
-- 確認すること:
--   - orders に INSERT（または ALL）のポリシーが無い。orders_detail に書き込み系のポリシーが無い。SELECT のポリシーは残っている
--   - anon / authenticated に、orders の INSERT・DELETE・TRUNCATE・TRIGGER・REFERENCES の権限が、テーブル単位・列単位とも無い
--     （orders_detail は UPDATE も）。アーカイブ 2 テーブルには、どの権限も無い
--   - authenticated の SELECT、service_role の SELECT・INSERT・DELETE・TRUNCATE、RLS の有効化は残っている
--   - REST 相当（set local role）の直接 INSERT・DELETE・TRUNCATE は、権限で 42501（permission denied for table ...）になる
--   - RPC create_order_with_details は anon に EXECUTE が無く、authenticated で注文を作れる
--   - create_order_with_details のオーバーロードは 1 つ。アーカイブ 2 テーブルの RLS は有効
--   - 保守用の関数 6 つ（cron から呼ぶもの）の EXECUTE は anon・authenticated・PUBLIC に無く、service_role にある。
--     anon・authenticated の archive_old_orders(0) は 42501 で、orders の行は消えない
--   - archive_old_orders（SECURITY DEFINER）が所有者（postgres。cron と同じ）と service_role で動き、古い注文がアーカイブに移る
--   - auth.users の削除による orders.user_id の NULL 化が動く
begin;

create extension if not exists pgtap with schema extensions;

select plan(56);

-- テストデータ（rollback で消える）
-- u1: 注文者 / sp: 店舗 T971 の担当者
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000000014d1', 'customer-1214@example.test'),
  ('00000000-0000-0000-0000-0000000014d2', 'staff-1214@example.test');

insert into public.prefectures (name) values ('テスト県 1214');

insert into public.stores (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude)
values
  ('T971', 'テスト店 1214', (select id from public.prefectures where name = 'テスト県 1214'),
   'テスト住所', '2020-01-01', 35.0, 139.0);

insert into public.temperature_types (type_name) values ('テスト温度 1214');
insert into public.sizes (size_name) values ('テストサイズ 1214');
insert into public.products (product_name) values ('テスト商品 1214');

-- 商品マスタ（#1248: RPC は明細の小計を product_sizes.price × 数量と照合する）。テスト商品 × テストサイズ = 100
insert into public.product_sizes (product_id, size_id, price)
values (
  (select product_id from public.products where product_name = 'テスト商品 1214'),
  (select size_id from public.sizes where size_name = 'テストサイズ 1214'),
  100);

-- アーカイブされる古い注文（明細つき）。superuser で入れる（seed と同じ）
insert into public.orders
  (order_id, user_id, order_type, pickup_number, price_without_tax, price_with_tax,
   payment_method, tax_rate, store_number, usage, provided_status, created_at)
values
  ('T1214-OLD', '00000000-0000-0000-0000-0000000014d1', 1, '9710', 100, 110, 'test', 10, 'T971', 1, 'provided',
   now() - interval '24 months');

insert into public.orders_detail
  (order_id, user_id, product_id, temperature_type_id, size_id, count,
   subtotal_without_tax, product_name, unit_price_without_tax)
values
  ('T1214-OLD', '00000000-0000-0000-0000-0000000014d1',
   (select product_id from public.products where product_name = 'テスト商品 1214'),
   (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1214'),
   (select size_id from public.sizes where size_name = 'テストサイズ 1214'),
   1, 100, 'テスト商品 1214', 100);

-- ---------------------------------------------------------------------------
-- 1. ポリシー（3）
-- ---------------------------------------------------------------------------
select ok(
  not exists (select 1 from pg_policies
               where schemaname = 'public' and tablename = 'orders' and cmd in ('INSERT', 'ALL')),
  'orders に INSERT（または ALL）のポリシーが無い'
);

select ok(
  exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'orders' and cmd = 'SELECT'),
  'orders の SELECT のポリシーは残っている'
);

select ok(
  not exists (select 1 from pg_policies
               where schemaname = 'public' and tablename = 'orders_detail'
                 and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')),
  'orders_detail に INSERT / UPDATE / DELETE（または ALL）のポリシーが無い'
);

-- ---------------------------------------------------------------------------
-- 2. 権限（テーブル単位・列単位）（16）
--    has_column_privilege はテーブル単位の権限も含めて判定する。列単位の GRANT の残りを見るため、列ごとに調べる
-- ---------------------------------------------------------------------------
select ok(
  not exists (
    select 1 from unnest(array['INSERT', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) as p(priv)
     where has_table_privilege('anon', 'public.orders', p.priv)
  ),
  'anon に orders のテーブル単位の INSERT・DELETE・TRUNCATE・TRIGGER・REFERENCES 権限が無い'
);

select ok(
  not exists (
    select 1 from unnest(array['INSERT', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) as p(priv)
     where has_table_privilege('authenticated', 'public.orders', p.priv)
  ),
  'authenticated に orders のテーブル単位の INSERT・DELETE・TRUNCATE・TRIGGER・REFERENCES 権限が無い'
);

select ok(
  not exists (
    select 1 from pg_attribute a, unnest(array['INSERT', 'REFERENCES']) as p(priv)
     where a.attrelid = 'public.orders'::regclass and a.attnum > 0 and not a.attisdropped
       and has_column_privilege('anon', 'public.orders', a.attname, p.priv)
  ),
  'anon にどの列の INSERT・REFERENCES 権限も無い（orders）'
);

select ok(
  not exists (
    select 1 from pg_attribute a, unnest(array['INSERT', 'REFERENCES']) as p(priv)
     where a.attrelid = 'public.orders'::regclass and a.attnum > 0 and not a.attisdropped
       and has_column_privilege('authenticated', 'public.orders', a.attname, p.priv)
  ),
  'authenticated にどの列の INSERT・REFERENCES 権限も無い（orders）'
);

select ok(
  not exists (
    select 1 from unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) as p(priv)
     where has_table_privilege('anon', 'public.orders_detail', p.priv)
  ),
  'anon に orders_detail のテーブル単位の INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES 権限が無い'
);

select ok(
  not exists (
    select 1 from unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) as p(priv)
     where has_table_privilege('authenticated', 'public.orders_detail', p.priv)
  ),
  'authenticated に orders_detail のテーブル単位の INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES 権限が無い'
);

select ok(
  not exists (
    select 1 from pg_attribute a, unnest(array['INSERT', 'UPDATE', 'REFERENCES']) as p(priv)
     where a.attrelid = 'public.orders_detail'::regclass and a.attnum > 0 and not a.attisdropped
       and has_column_privilege('anon', 'public.orders_detail', a.attname, p.priv)
  ),
  'anon にどの列の INSERT・UPDATE・REFERENCES 権限も無い（orders_detail）'
);

select ok(
  not exists (
    select 1 from pg_attribute a, unnest(array['INSERT', 'UPDATE', 'REFERENCES']) as p(priv)
     where a.attrelid = 'public.orders_detail'::regclass and a.attnum > 0 and not a.attisdropped
       and has_column_privilege('authenticated', 'public.orders_detail', a.attname, p.priv)
  ),
  'authenticated にどの列の INSERT・UPDATE・REFERENCES 権限も無い（orders_detail）'
);

select ok(
  has_table_privilege('authenticated', 'public.orders', 'SELECT'),
  'authenticated の orders の SELECT 権限は残っている'
);

select ok(
  has_table_privilege('authenticated', 'public.orders_detail', 'SELECT'),
  'authenticated の orders_detail の SELECT 権限は残っている'
);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.orders'::regclass),
  'orders の RLS は有効'
);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.orders_detail'::regclass),
  'orders_detail の RLS は有効'
);

select ok(
  has_table_privilege('service_role', 'public.orders', 'SELECT')
  and has_table_privilege('service_role', 'public.orders', 'INSERT')
  and has_table_privilege('service_role', 'public.orders', 'DELETE')
  and has_table_privilege('service_role', 'public.orders', 'TRUNCATE'),
  'service_role の orders の SELECT・INSERT・DELETE・TRUNCATE 権限は残っている'
);

-- アーカイブ 2 テーブル（テーブル単位と列単位。どの権限も無い）
select ok(
  not exists (
    select 1
      from unnest(array['orders_archive', 'orders_detail_archive']) as t(name),
           unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) as p(priv)
     where has_table_privilege('anon', 'public.' || t.name, p.priv)
        or has_table_privilege('authenticated', 'public.' || t.name, p.priv)
  ),
  'anon・authenticated にアーカイブ 2 テーブルのテーブル単位の権限が無い'
);

select ok(
  not exists (
    select 1
      from unnest(array['orders_archive', 'orders_detail_archive']) as t(name)
      join pg_attribute a on a.attrelid = ('public.' || t.name)::regclass and a.attnum > 0 and not a.attisdropped,
           unnest(array['SELECT', 'INSERT', 'UPDATE', 'REFERENCES']) as p(priv)
     where has_column_privilege('anon', 'public.' || t.name, a.attname, p.priv)
        or has_column_privilege('authenticated', 'public.' || t.name, a.attname, p.priv)
  ),
  'anon・authenticated にアーカイブ 2 テーブルのどの列の権限も無い'
);

-- ---------------------------------------------------------------------------
-- 3. RPC create_order_with_details の実行権限（4）
-- ---------------------------------------------------------------------------
select ok(
  not has_function_privilege('anon',
    'public.create_order_with_details(varchar, varchar, smallint, smallint, varchar, integer, integer, varchar, jsonb, smallint, integer)',
    'EXECUTE'),
  'anon は create_order_with_details を EXECUTE できない'
);

select ok(
  not exists (
    select 1
      from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) as a
     where p.oid = 'public.create_order_with_details(varchar, varchar, smallint, smallint, varchar, integer, integer, varchar, jsonb, smallint, integer)'::regprocedure
       and a.grantee = 0
       and a.privilege_type = 'EXECUTE'
  ),
  'PUBLIC に create_order_with_details の EXECUTE が無い'
);

select ok(
  has_function_privilege('authenticated',
    'public.create_order_with_details(varchar, varchar, smallint, smallint, varchar, integer, integer, varchar, jsonb, smallint, integer)',
    'EXECUTE'),
  'authenticated は create_order_with_details を EXECUTE できる'
);

select ok(
  has_function_privilege('service_role',
    'public.create_order_with_details(varchar, varchar, smallint, smallint, varchar, integer, integer, varchar, jsonb, smallint, integer)',
    'EXECUTE'),
  'service_role は create_order_with_details を EXECUTE できる'
);

select is(
  (select count(*)::int from pg_proc
    where pronamespace = 'public'::regnamespace and proname = 'create_order_with_details'),
  1,
  'create_order_with_details のオーバーロードは 1 つだけ'
);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.orders_archive'::regclass)
  and (select relrowsecurity from pg_class where oid = 'public.orders_detail_archive'::regclass),
  'orders_archive・orders_detail_archive の RLS は有効'
);

-- ---------------------------------------------------------------------------
-- 4. 直接の書き込みは、権限で 42501（トリガー・ポリシーに届かない）（10 + 状態の確認 1）
--    自分の user_id で、store_number・金額・provided_status・pickup_number を指定した場合
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014d1","role":"authenticated"}', true);

select throws_ok(
  $$ insert into public.orders
       (order_id, user_id, order_type, pickup_number, price_without_tax, price_with_tax,
        payment_method, tax_rate, store_number, usage)
     values ('T1214-DIRECT-1', '00000000-0000-0000-0000-0000000014d1', 1, '9711', 1, 1, 'test', 10, 'T971', 1) $$,
  '42501', 'permission denied for table orders',
  'authenticated の直接 INSERT（自分の user_id・任意の金額）は権限で拒否される'
);

select throws_ok(
  $$ insert into public.orders
       (order_id, user_id, order_type, pickup_number, price_without_tax, price_with_tax,
        payment_method, tax_rate, store_number, usage, provided_status)
     values ('T1214-DIRECT-2', '00000000-0000-0000-0000-0000000014d1', 1, '0001', 0, 0, 'test', 0, 'T971', 1, 'provided') $$,
  '42501', 'permission denied for table orders',
  'authenticated の直接 INSERT（provided_status・pickup_number を指定）は権限で拒否される'
);

select throws_ok(
  $$ insert into public.orders_detail
       (order_id, user_id, product_id, count, subtotal_without_tax, product_name, unit_price_without_tax)
     values ('T1214-OLD', '00000000-0000-0000-0000-0000000014d1', 1, 1, 1, 'x', 1) $$,
  '42501', 'permission denied for table orders_detail',
  'authenticated の orders_detail への直接 INSERT は権限で拒否される'
);

select throws_ok(
  $$ update public.orders_detail set subtotal_without_tax = 1 where order_id = 'T1214-OLD' $$,
  '42501', 'permission denied for table orders_detail',
  'authenticated の orders_detail への直接 UPDATE は権限で拒否される'
);

select throws_ok(
  $$ delete from public.orders where order_id = 'T1214-OLD' $$,
  '42501', 'permission denied for table orders',
  'authenticated の直接 DELETE（自分の注文）は権限で拒否される'
);

select throws_ok(
  $$ delete from public.orders_detail where order_id = 'T1214-OLD' $$,
  '42501', 'permission denied for table orders_detail',
  'authenticated の orders_detail への直接 DELETE は権限で拒否される'
);

select throws_ok(
  $$ truncate public.orders $$,
  '42501', 'permission denied for table orders',
  'authenticated の TRUNCATE は権限で拒否される'
);

reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ insert into public.orders
       (order_id, user_id, order_type, pickup_number, price_without_tax, price_with_tax,
        payment_method, tax_rate, store_number, usage)
     values ('T1214-DIRECT-3', '00000000-0000-0000-0000-0000000014d1', 1, '9712', 1, 1, 'test', 10, 'T971', 1) $$,
  '42501', 'permission denied for table orders',
  'anon の直接 INSERT は権限で拒否される'
);

select throws_ok(
  $$ delete from public.orders $$,
  '42501', 'permission denied for table orders',
  'anon の where なしの DELETE は権限で拒否される'
);

select throws_ok(
  $$ truncate public.orders $$,
  '42501', 'permission denied for table orders',
  'anon の TRUNCATE は権限で拒否される'
);

reset role;
select is(
  (select count(*)::int from public.orders where order_id like 'T1214-DIRECT-%')
  + (select count(*)::int from public.orders where order_id = 'T1214-OLD'),
  1,
  '拒否された書き込みは反映されていない（直接 INSERT した行は無く、T1214-OLD は残っている）'
);

-- ---------------------------------------------------------------------------
-- 5. RPC: anon は呼べず、authenticated は注文を作れる（1 + 5）
-- ---------------------------------------------------------------------------
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ select public.create_order_with_details('T1214-RPC-ANON', 'T971', 1::smallint, 1::smallint, '9713', 100, 110, 'test', '[]'::jsonb) $$,
  '42501', 'permission denied for function create_order_with_details',
  'anon は RPC を呼べない（EXECUTE 権限が無い）'
);

reset role;
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014d1","role":"authenticated"}', true);

select lives_ok(
  $$ select public.create_order_with_details(
       'T1214-RPC', 'T971', 1::smallint, 1::smallint, '9714', 100, 110, 'クレジットカード',
       jsonb_build_array(jsonb_build_object(
         'product_id', (select product_id from public.products where product_name = 'テスト商品 1214'),
         'temperature_type_id', (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1214'),
         'size_id', (select size_id from public.sizes where size_name = 'テストサイズ 1214'),
         'count', 1,
         'subtotal_without_tax', 100))) $$,
  'authenticated は RPC で注文を作れる（INSERT 権限が無くても）'
);

reset role;
select is(
  (select provided_status::text || '/' || user_id::text || '/' || store_number || '/' || price_with_tax
     from public.orders where order_id = 'T1214-RPC'),
  'pending/00000000-0000-0000-0000-0000000014d1/T971/110',
  'RPC の注文は pending で、user_id は呼び出した利用者、金額が反映されている'
);

select is(
  (select count(*)::int from public.orders_detail
    where order_id = 'T1214-RPC' and user_id = '00000000-0000-0000-0000-0000000014d1'
      and subtotal_without_tax = 100 and product_name = 'テスト商品 1214'),
  1,
  'RPC で orders_detail の行も作られている'
);

set local role authenticated;
select is(
  (select count(*)::int from public.orders where order_id = 'T1214-RPC'),
  1,
  'authenticated は自分の注文を SELECT できる（SELECT 権限とポリシーが残っている）'
);

select is(
  (select count(*)::int from public.orders_detail where order_id = 'T1214-RPC'),
  1,
  'authenticated は自分の注文の明細を SELECT できる'
);
reset role;

-- ---------------------------------------------------------------------------
-- 5b. 保守用の関数（cron から呼ぶ 6 つ）は anon・authenticated・PUBLIC から呼べない（2 + 4）
--     archive_old_orders(0) は orders を全部アーカイブへ移して消す。呼べてはならない
-- ---------------------------------------------------------------------------
select ok(
  not exists (
    select 1
      from unnest(array[
        'public.archive_old_orders(integer)',
        'public.archive_old_star_usage(integer)',
        'public.cleanup_expired_user_tickets(integer)',
        'public.cleanup_abandoned_carts(integer)',
        'public.cleanup_expired_pre_signup_users(integer)',
        'public.cleanup_email_check_rate_limits(integer)'
      ]) as f(sig)
     where has_function_privilege('anon', f.sig, 'EXECUTE')
        or has_function_privilege('authenticated', f.sig, 'EXECUTE')
        or exists (
          select 1
            from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) as a
           where p.oid = f.sig::regprocedure and a.grantee = 0 and a.privilege_type = 'EXECUTE')
  ),
  '保守用の関数 6 つの EXECUTE が anon・authenticated・PUBLIC に無い'
);

select ok(
  not exists (
    select 1
      from unnest(array[
        'public.archive_old_orders(integer)',
        'public.archive_old_star_usage(integer)',
        'public.cleanup_expired_user_tickets(integer)',
        'public.cleanup_abandoned_carts(integer)',
        'public.cleanup_expired_pre_signup_users(integer)',
        'public.cleanup_email_check_rate_limits(integer)'
      ]) as f(sig)
     where not has_function_privilege('service_role', f.sig, 'EXECUTE')
  ),
  '保守用の関数 6 つの EXECUTE が service_role にある'
);

create temp table _orders_before as select count(*)::int as n from public.orders;
grant select on _orders_before to anon, authenticated;

set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ select public.archive_old_orders(0) $$,
  '42501', 'permission denied for function archive_old_orders',
  'anon は archive_old_orders(0) を呼べない'
);

reset role;
select is(
  (select count(*)::int from public.orders),
  (select n from _orders_before),
  'anon の archive_old_orders(0) のあとも orders の行は 1 件も消えていない'
);

set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014d1","role":"authenticated"}', true);

select throws_ok(
  $$ select public.archive_old_orders(0) $$,
  '42501', 'permission denied for function archive_old_orders',
  'authenticated は archive_old_orders(0) を呼べない'
);

reset role;
select is(
  (select count(*)::int from public.orders),
  (select n from _orders_before),
  'authenticated の archive_old_orders(0) のあとも orders の行は 1 件も消えていない'
);

-- ---------------------------------------------------------------------------
-- 6. archive_old_orders は所有者と service_role で動く（SECURITY DEFINER は所有者の権限）（2 + 6）
--    pg_cron は所有者（postgres）として呼ぶ。service_role は GRANT で呼べる
-- ---------------------------------------------------------------------------
select lives_ok(
  $$ select public.archive_old_orders(18) $$,
  '所有者（postgres。cron と同じ）は archive_old_orders を実行できる（古い注文が移る）'
);

set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);

select lives_ok(
  $$ select public.archive_old_orders(18) $$,
  'service_role は archive_old_orders を実行できる（権限の撤去の影響を受けない）'
);
reset role;

select is(
  (select count(*)::int from public.orders_archive where order_id = 'T1214-OLD'),
  1,
  '古い注文が orders_archive に移っている'
);

select is(
  (select count(*)::int from public.orders_detail_archive where order_id = 'T1214-OLD'),
  1,
  '古い注文の明細が orders_detail_archive に移っている'
);

select is(
  (select count(*)::int from public.orders where order_id = 'T1214-OLD')
  + (select count(*)::int from public.orders_detail where order_id = 'T1214-OLD'),
  0,
  '古い注文と明細が orders / orders_detail から消えている'
);

select is(
  (select count(*)::int from public.orders where order_id = 'T1214-RPC'),
  1,
  '新しい注文（RPC で作成）は orders に残っている'
);

select is(
  (select user_id::text from public.orders_archive where order_id = 'T1214-OLD'),
  '00000000-0000-0000-0000-0000000014d1',
  'アーカイブされた注文の user_id が引き継がれている'
);

-- ---------------------------------------------------------------------------
-- 7. auth.users の削除による orders.user_id の NULL 化（連鎖更新）は動く（2）
--    連鎖更新はテーブルの所有者として動き、権限の撤去の影響を受けない
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '', true);

select lives_ok(
  $$ delete from auth.users where id = '00000000-0000-0000-0000-0000000014d1' $$,
  'auth.users の行を削除できる（orders の ON DELETE SET NULL が権限で止まらない）'
);

select is(
  (select count(*)::int from public.orders o
    join public.orders_detail od on od.order_id = o.order_id
   where o.order_id = 'T1214-RPC' and o.user_id is null and od.user_id is null),
  1,
  'ユーザー削除後、RPC で作った注文と明細の user_id が NULL になっている'
);

select * from finish();

rollback;
