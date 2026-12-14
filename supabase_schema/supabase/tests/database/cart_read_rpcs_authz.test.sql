-- Issue #1373（#1239 の候補 3）: カートの読み取り RPC 3 つの認可のテスト
--   get_cart_details / get_cart_with_store / get_select_store_drive_thru_status
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261203100000_restrict_cart_read_rpcs_to_own_user.sql 以降で通る。
--
-- 確認するのは、実行権限（PUBLIC・anon は不可）、本体に本人確認があること、
-- 他人の user_id を渡すと 0 行になること、本人の user_id ならこれまでどおり読めること。
begin;

create extension if not exists pgtap with schema extensions;

select plan(27);

-- テスト用の利用者 2 人（A, B）。どちらもカートと明細を持つ（店舗は別々）
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-000000001373', 'cart-rpc-a-1373@example.test'),
  ('00000000-0000-0000-0000-0000000013b3', 'cart-rpc-b-1373@example.test');

-- seed.sql に依存しないよう、都道府県・店舗・商品はテスト内で作る（rollback で消える）
insert into public.prefectures (name) values ('テスト県 1373');

insert into public.stores
  (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude, is_drive_thru_available)
values
  ('T931', 'テスト店 1373 A', (select id from public.prefectures where name = 'テスト県 1373'),
   'テスト住所 A', '2020-01-01', 35.0, 139.0, true),
  ('T932', 'テスト店 1373 B', (select id from public.prefectures where name = 'テスト県 1373'),
   'テスト住所 B', '2020-01-01', 35.0, 139.0, false);

insert into public.carts (user_id, store_number)
values
  ('00000000-0000-0000-0000-000000001373', 'T931'),
  ('00000000-0000-0000-0000-0000000013b3', 'T932');

insert into public.sizes (size_name) values ('テストサイズ 1373');
insert into public.temperature_types (type_name) values ('テスト温度 1373');
insert into public.products (product_name) values ('テスト商品 1373');

insert into public.carts_detail
  (user_id, item_index, product_id, temperature_type_id, size_id, count, subtotal_without_tax)
select u.user_id, 1,
       (select product_id from public.products where product_name = 'テスト商品 1373'),
       (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1373'),
       (select size_id from public.sizes where size_name = 'テストサイズ 1373'),
       1, 500
  from (values
    ('00000000-0000-0000-0000-000000001373'::uuid),
    ('00000000-0000-0000-0000-0000000013b3'::uuid)
  ) as u(user_id);

-- ---------------------------------------------------------------------------
-- 1. 実行権限: PUBLIC・anon は不可、authenticated・service_role は可（12）
-- ---------------------------------------------------------------------------
select ok(
  not has_function_privilege('anon', f, 'EXECUTE'),
  f || ': anon は EXECUTE できない'
)
from unnest(array[
  'public.get_cart_details(uuid)',
  'public.get_cart_with_store(uuid)',
  'public.get_select_store_drive_thru_status(uuid)'
]) as f;

select ok(
  not exists (
    select 1
      from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) as a
     where p.oid = f::regprocedure
       and a.grantee = 0
       and a.privilege_type = 'EXECUTE'
  ),
  f || ': PUBLIC には EXECUTE がない'
)
from unnest(array[
  'public.get_cart_details(uuid)',
  'public.get_cart_with_store(uuid)',
  'public.get_select_store_drive_thru_status(uuid)'
]) as f;

select ok(
  has_function_privilege('authenticated', f, 'EXECUTE'),
  f || ': authenticated は EXECUTE できる'
)
from unnest(array[
  'public.get_cart_details(uuid)',
  'public.get_cart_with_store(uuid)',
  'public.get_select_store_drive_thru_status(uuid)'
]) as f;

select ok(
  has_function_privilege('service_role', f, 'EXECUTE'),
  f || ': service_role は EXECUTE できる'
)
from unnest(array[
  'public.get_cart_details(uuid)',
  'public.get_cart_with_store(uuid)',
  'public.get_select_store_drive_thru_status(uuid)'
]) as f;

-- ---------------------------------------------------------------------------
-- 2. 本体に、呼び出し元との一致の確認がある（消されたら気づけるようにする）（3）
-- ---------------------------------------------------------------------------
select matches(
  pg_get_functiondef(f::regprocedure),
  'auth\.uid\(\)',
  f || ': 本体が auth.uid() で呼び出し元を確認している'
)
from unnest(array[
  'public.get_cart_details(uuid)',
  'public.get_cart_with_store(uuid)',
  'public.get_select_store_drive_thru_status(uuid)'
]) as f;

-- ---------------------------------------------------------------------------
-- 3. 本人（A）の user_id では、これまでどおり読める（4）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000001373","role":"authenticated"}', true);

select is(
  (select count(*)::int from public.get_cart_details('00000000-0000-0000-0000-000000001373')),
  1,
  '本人の user_id では、カートの明細が返る（get_cart_details）'
);

select is(
  (select subtotal_without_tax from public.get_cart_details('00000000-0000-0000-0000-000000001373')),
  500,
  '本人のカートの明細の中身が返る（get_cart_details）'
);

select is(
  (select store_name from public.get_cart_with_store('00000000-0000-0000-0000-000000001373')),
  'テスト店 1373 A',
  '本人の user_id では、カートと選択中の店舗が返る（get_cart_with_store）'
);

select is(
  (select is_drive_thru_available from public.get_select_store_drive_thru_status('00000000-0000-0000-0000-000000001373')),
  true,
  '本人の user_id では、選択中の店舗のドライブスルー可否が返る（get_select_store_drive_thru_status）'
);

-- ---------------------------------------------------------------------------
-- 4. 他人（B）の user_id を渡しても、0 行になる（例外にはならない）（3）
--    呼び出し元は A のまま。p_user_id = auth.uid() の確認が無ければ、B のカートが返ってしまう
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int from public.get_cart_details('00000000-0000-0000-0000-0000000013b3')),
  0,
  'A が B の user_id を渡しても、B の明細は 0 行（get_cart_details）'
);

select is(
  (select count(*)::int from public.get_cart_with_store('00000000-0000-0000-0000-0000000013b3')),
  0,
  'A が B の user_id を渡しても、B のカートは 0 行（get_cart_with_store）'
);

select is(
  (select count(*)::int from public.get_select_store_drive_thru_status('00000000-0000-0000-0000-0000000013b3')),
  0,
  'A が B の user_id を渡しても、B の店舗は 0 行（get_select_store_drive_thru_status）'
);

-- ---------------------------------------------------------------------------
-- 5. 呼び出し元を B にすると、B 本人のデータが返り、A のデータは返らない（1）
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000013b3","role":"authenticated"}', true);

select is(
  (select store_name from public.get_cart_with_store('00000000-0000-0000-0000-0000000013b3')),
  'テスト店 1373 B',
  '呼び出し元が B なら、B 本人のカートの店舗が返る'
);

-- ---------------------------------------------------------------------------
-- 5b. auth.uid() が NULL（JWT に sub が無い authenticated）のときは、本人の user_id を渡しても 0 行（1）
--     比較が NULL になって全行が返る（または一致扱いになる）変更を、検出する
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);

select is(
  (select count(*)::int from public.get_cart_with_store('00000000-0000-0000-0000-000000001373')),
  0,
  'auth.uid() が NULL のときは、本人の user_id を渡しても 0 行（get_cart_with_store）'
);

-- ---------------------------------------------------------------------------
-- 6. anon（未ログイン）は、3 つとも呼べない（permission denied = 42501）（3）
-- ---------------------------------------------------------------------------
reset role;
set local role anon;

select throws_ok(
  $$ select * from public.get_cart_details('00000000-0000-0000-0000-000000001373') $$,
  '42501',
  null,
  'anon は get_cart_details を呼べない'
);

select throws_ok(
  $$ select * from public.get_cart_with_store('00000000-0000-0000-0000-000000001373') $$,
  '42501',
  null,
  'anon は get_cart_with_store を呼べない'
);

select throws_ok(
  $$ select * from public.get_select_store_drive_thru_status('00000000-0000-0000-0000-000000001373') $$,
  '42501',
  null,
  'anon は get_select_store_drive_thru_status を呼べない'
);

reset role;

select * from finish();

rollback;
