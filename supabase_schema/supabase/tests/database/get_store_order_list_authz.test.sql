-- Issue #1072 / 設計書 0011: get_store_order_list の認可と、状態・時刻・利用区分のテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261103090000_store_order_list_today_only.sql 以降で通る。
--
-- 注文データ（受取待ち・準備中・受取済・キャンセル・前日の受取待ちの 5 件）は、テスト内で作って rollback で消す。
-- 確認するのは、状態の絞り込み・当日（日本時間 0:00 以降）だけが返ること・並び・戻り値の列、
-- 実行権限・本体に本人確認があること・他人の user_id で 0 行になること・
-- store_profiles を本人の行だけ読めること（店舗アカウントの判定がこれに依存する）。
begin;

create extension if not exists pgtap with schema extensions;

select plan(24);

insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000000010a1', 'store-a-1072@example.test'),
  ('00000000-0000-0000-0000-0000000010b1', 'store-b-1072@example.test');

-- seed.sql に依存しないよう、都道府県はテスト内で作る（rollback で消える）
insert into public.prefectures (name) values ('テスト県 1072');

-- 注文データ: 店舗 T901 のスタッフ a に、状態の違う 4 件の注文を用意する
insert into public.stores (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude)
values
  ('T901', 'テスト店 1072', (select id from public.prefectures where name = 'テスト県 1072'),
   'テスト住所', '2020-01-01', 35.0, 139.0),
  ('T902', 'テスト店 1072 別店', (select id from public.prefectures where name = 'テスト県 1072'),
   'テスト住所', '2020-01-01', 35.0, 139.0);

-- a1 は T901（注文のある店）、b1 は T902（別の店）の担当者
insert into public.store_profiles (store_number, user_id)
values ('T901', '00000000-0000-0000-0000-0000000010a1'),
       ('T902', '00000000-0000-0000-0000-0000000010b1');

insert into public.temperature_types (type_name) values ('テスト温度 1072');
insert into public.sizes (size_name) values ('テストサイズ 1072');
insert into public.products (product_name) values ('テスト商品 1072');

-- 「当日」は、日本時間（Asia/Tokyo）の 0:00 以降。now() からの引き算で時刻を作ると、
-- 日本時間の 0〜2 時に実行したとき、前日の扱いになって落ちるため、当日の 0:00 を基準にする。
--   PENDING   : 当日の 0:00 ちょうど（境界。当日に含まれる）
--   YESTERDAY : 当日の 0:00 の 1 秒前（前日。含まれない）
insert into public.orders
  (order_id, order_type, pickup_number, price_without_tax, price_with_tax,
   payment_method, tax_rate, store_number, usage, provided_status, created_at)
values
  ('T1072-PENDING',   1, '9001', 100, 110, 'test', 10, 'T901', 2, 'pending',
    (date_trunc('day', now() at time zone 'Asia/Tokyo') at time zone 'Asia/Tokyo')),
  ('T1072-PREPARING', 1, '9002', 100, 110, 'test', 10, 'T901', 1, 'preparing',
    (date_trunc('day', now() at time zone 'Asia/Tokyo') at time zone 'Asia/Tokyo') + interval '1 minute'),
  ('T1072-PROVIDED',  1, '9003', 100, 110, 'test', 10, 'T901', 1, 'provided',
    (date_trunc('day', now() at time zone 'Asia/Tokyo') at time zone 'Asia/Tokyo') + interval '2 minutes'),
  ('T1072-CANCELLED', 1, '9004', 100, 110, 'test', 10, 'T901', 1, 'cancelled',
    (date_trunc('day', now() at time zone 'Asia/Tokyo') at time zone 'Asia/Tokyo') + interval '3 minutes'),
  ('T1072-YESTERDAY', 1, '9005', 100, 110, 'test', 10, 'T901', 1, 'pending',
    (date_trunc('day', now() at time zone 'Asia/Tokyo') at time zone 'Asia/Tokyo') - interval '1 second');

insert into public.orders_detail
  (order_id, product_id, temperature_type_id, size_id, count,
   subtotal_without_tax, product_name, unit_price_without_tax)
select o.order_id,
       (select product_id from public.products where product_name = 'テスト商品 1072'),
       (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1072'),
       (select size_id from public.sizes where size_name = 'テストサイズ 1072'),
       1, 100, 'テスト商品 1072', 100
  from public.orders o
 where o.order_id like 'T1072-%';

-- ---------------------------------------------------------------------------
-- 1. 実行権限: PUBLIC・anon は不可、authenticated・service_role は可
-- ---------------------------------------------------------------------------
select ok(
  not has_function_privilege('anon', 'public.get_store_order_list(uuid)', 'EXECUTE'),
  'anon は EXECUTE できない'
);

select ok(
  not exists (
    select 1
      from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) as a
     where p.oid = 'public.get_store_order_list(uuid)'::regprocedure
       and a.grantee = 0
       and a.privilege_type = 'EXECUTE'
  ),
  'PUBLIC には EXECUTE がない'
);

select ok(
  has_function_privilege('authenticated', 'public.get_store_order_list(uuid)', 'EXECUTE'),
  'authenticated は EXECUTE できる'
);

select ok(
  has_function_privilege('service_role', 'public.get_store_order_list(uuid)', 'EXECUTE'),
  'service_role は EXECUTE できる'
);

-- ---------------------------------------------------------------------------
-- 2. 本体に、呼び出し元との一致の確認がある（消されたら気づけるようにする）
-- ---------------------------------------------------------------------------
select matches(
  pg_get_functiondef('public.get_store_order_list(uuid)'::regprocedure),
  'auth\.uid\(\)',
  '本体が auth.uid() で呼び出し元を確認している'
);

-- ---------------------------------------------------------------------------
-- 3. 他人の user_id を渡しても、0 行になる（例外にはならない）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);

select lives_ok(
  $$ select * from public.get_store_order_list('00000000-0000-0000-0000-0000000010b1') $$,
  '他人の user_id を渡しても、例外にならない'
);

select is(
  (select count(*)::int from public.get_store_order_list('00000000-0000-0000-0000-0000000010b1')),
  0,
  '他人の user_id を渡すと、0 行になる'
);

-- 呼び出し元が b1（別の店舗の担当者）で、p_user_id に a1（注文のある店舗の担当者）を渡す。
-- p_user_id = auth.uid() の確認が無ければ、a1 の注文が返ってしまう
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000010b1","role":"authenticated"}', true);

select lives_ok(
  $$ select * from public.get_store_order_list('00000000-0000-0000-0000-0000000010a1') $$,
  '別の店舗の担当者が a1 の user_id を渡しても、例外にならない'
);

select is(
  (select count(*)::int from public.get_store_order_list('00000000-0000-0000-0000-0000000010a1')),
  0,
  '別の店舗の担当者が a1 の user_id を渡しても、a1 の注文は 0 行'
);

-- 以降の検査は本人（a1）に戻す
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);

-- ---------------------------------------------------------------------------
-- 3b. 戻り値の列（設計書 0011）: provided_status / created_at / usage があり、eat_in_takeout は無い
-- ---------------------------------------------------------------------------
select matches(
  pg_get_function_result('public.get_store_order_list(uuid)'::regprocedure),
  'provided_status character varying',
  '戻り値に provided_status がある'
);

select matches(
  pg_get_function_result('public.get_store_order_list(uuid)'::regprocedure),
  'created_at timestamp with time zone',
  '戻り値に created_at がある'
);

select matches(
  pg_get_function_result('public.get_store_order_list(uuid)'::regprocedure),
  'usage integer',
  '戻り値に usage（integer）がある'
);

select doesnt_match(
  pg_get_function_result('public.get_store_order_list(uuid)'::regprocedure),
  'eat_in_takeout',
  '戻り値に eat_in_takeout は無い'
);

-- ---------------------------------------------------------------------------
-- 3c. 本人の user_id では、pending と preparing だけが、古い順に返る
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int from public.get_store_order_list('00000000-0000-0000-0000-0000000010a1')),
  2,
  '本人の user_id では、未提供の 2 件だけが返る'
);

select set_eq(
  $$ select order_id from public.get_store_order_list('00000000-0000-0000-0000-0000000010a1') $$,
  array['T1072-PENDING', 'T1072-PREPARING']::varchar[],
  'pending と preparing は返り、provided と cancelled は返らない'
);

select is(
  (select array_agg(order_id::text) from public.get_store_order_list('00000000-0000-0000-0000-0000000010a1')),
  array['T1072-PENDING', 'T1072-PREPARING'],
  '古い注文（created_at が小さい方）が先に返る'
);

-- 当日（日本時間 0:00 以降）の注文だけが返る。前日の未提供の注文は、返らない
select is(
  (select count(*)::int from public.orders where order_id = 'T1072-YESTERDAY' and provided_status = 'pending'),
  1,
  '前日の未提供の注文（YESTERDAY）が、テストデータとして存在する（絞り込みの検査が空振りしない）'
);

select is(
  (select count(*)::int from public.get_store_order_list('00000000-0000-0000-0000-0000000010a1')
    where order_id = 'T1072-YESTERDAY'),
  0,
  '前日（日本時間 0:00 の 1 秒前）の未提供の注文は、返らない。0:00 ちょうど（PENDING）は返る'
);

select is(
  (select usage from public.get_store_order_list('00000000-0000-0000-0000-0000000010a1')
    where order_id = 'T1072-PENDING'),
  2,
  'usage に注文の利用区分が入る'
);

select is(
  (select provided_status from public.get_store_order_list('00000000-0000-0000-0000-0000000010a1')
    where order_id = 'T1072-PREPARING'),
  'preparing'::varchar,
  'provided_status に注文の状態が入る'
);

-- ---------------------------------------------------------------------------
-- 4. store_profiles: 本人の行だけ読める（店舗アカウントの判定が、これに依存する）
-- ---------------------------------------------------------------------------
reset role;

-- anon（未ログイン）は呼べない（permission denied = 42501）
set local role anon;

select throws_ok(
  $$ select * from public.get_store_order_list('00000000-0000-0000-0000-0000000010a1') $$,
  '42501',
  null,
  'anon は get_store_order_list を呼べない'
);

reset role;

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'store_profiles' and cmd = 'SELECT'),
  1,
  'store_profiles の SELECT ポリシーは1つだけ'
);

select matches(
  (select qual from pg_policies
    where schemaname = 'public' and tablename = 'store_profiles' and cmd = 'SELECT'),
  'user_id',
  'store_profiles の SELECT ポリシーは user_id で絞っている'
);

select isnt(
  (select qual from pg_policies
    where schemaname = 'public' and tablename = 'store_profiles' and cmd = 'SELECT'),
  'true',
  'store_profiles の SELECT ポリシーは無条件（true）で許可しない'
);

select * from finish();

rollback;
