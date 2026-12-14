-- Issue #1256: create_order_with_details の頻度制限（1 時間に 3 注文まで）と商品数の上限（10 点）のテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261106100000_reword_order_limit_errors.sql 適用後の状態そのままで通る
-- （seed.sql にも依存しない）。
--
-- 期待値は仕様（Issue #1256 の決定）から書いている:
--   - 同じアカウントから 1 時間に 3 注文まで。4 件目は ERRCODE 54000（オーダーは、1時間で3回までです。）で拒否
--   - 商品数（全明細の count の合計）は 10 点まで。超過は ORD01。10 点ちょうどは通る
--   - 利用者ごとに数える（R1 が上限でも R2 は注文できる）
--   - 窓は now() - 1 時間 以降。1 時間 1 秒前の注文は数えず、ちょうど 1 時間前は数える（>=）
--     （トランザクション内では now() が一定なので、結果は毎回同じ）
--   - 検査の順: 入力の検証（点数）が先。上限に達していても、11 点の注文は ORD01
--   - 拒否された 4 件目の行は orders に残らない
--   orders.created_at は INSERT のときに指定する（UPDATE は guard_orders_update が拒否する）。
begin;

create extension if not exists pgtap with schema extensions;

select plan(11);

-- テストデータ（rollback で消える）
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-000000125601', 'customer-1256-r1@example.test'),
  ('00000000-0000-0000-0000-000000125602', 'customer-1256-r2@example.test'),
  ('00000000-0000-0000-0000-000000125603', 'customer-1256-r3@example.test'),
  ('00000000-0000-0000-0000-000000125604', 'customer-1256-r4@example.test'),
  ('00000000-0000-0000-0000-000000125605', 'customer-1256-r5@example.test');

insert into public.prefectures (name) values ('テスト県 T1256');

insert into public.stores (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude)
values
  ('T982', 'テスト店 T1256', (select id from public.prefectures where name = 'テスト県 T1256'),
   'テスト住所', '2020-01-01', 35.0, 139.0);

insert into public.temperature_types (type_name) values ('テスト温度 T1256');
insert into public.sizes (size_name) values ('テストサイズ T1256');   -- 価格 300
insert into public.products (product_name) values ('テスト商品 T1256');

insert into public.product_sizes (product_id, size_id, price)
values (
  (select product_id from public.products where product_name = 'テスト商品 T1256'),
  (select size_id from public.sizes where size_name = 'テストサイズ T1256'),
  300);

-- 明細 1 件の JSON を作る補助（rollback で消える）。価格 300 のサイズ
create function public.t1256_detail(p_count integer, p_subtotal integer)
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'product_id', (select product_id from public.products where product_name = 'テスト商品 T1256'),
    'temperature_type_id', (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 T1256'),
    'size_id', (select size_id from public.sizes where size_name = 'テストサイズ T1256'),
    'count', p_count,
    'subtotal_without_tax', p_subtotal)
$$;
grant execute on function public.t1256_detail(integer, integer) to authenticated;

-- 窓の検査用の過去の注文（superuser で INSERT。created_at を指定できるのは INSERT のときだけ）
insert into public.orders
  (order_id, user_id, order_type, pickup_number, price_without_tax, price_with_tax,
   payment_method, tax_rate, store_number, usage, provided_status, created_at)
values
  ('T1256-OLD-1', '00000000-0000-0000-0000-000000125603', 1, '9821', 300, 330, 'test', 10, 'T982', 1, 'pending', now() - interval '1 hour 1 second'),
  ('T1256-OLD-2', '00000000-0000-0000-0000-000000125603', 1, '9821', 300, 330, 'test', 10, 'T982', 1, 'pending', now() - interval '1 hour 1 second'),
  ('T1256-OLD-3', '00000000-0000-0000-0000-000000125603', 1, '9821', 300, 330, 'test', 10, 'T982', 1, 'pending', now() - interval '1 hour 1 second'),
  ('T1256-EDGE-1', '00000000-0000-0000-0000-000000125604', 1, '9821', 300, 330, 'test', 10, 'T982', 1, 'pending', now() - interval '1 hour'),
  ('T1256-EDGE-2', '00000000-0000-0000-0000-000000125604', 1, '9821', 300, 330, 'test', 10, 'T982', 1, 'pending', now() - interval '1 hour'),
  ('T1256-EDGE-3', '00000000-0000-0000-0000-000000125604', 1, '9821', 300, 330, 'test', 10, 'T982', 1, 'pending', now() - interval '1 hour');

-- ---------------------------------------------------------------------------
-- 1. R1: 3 回は通り、4 回目は 54000 で拒否される（lives_ok 3 + throws_ok 1）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000125601","role":"authenticated"}', true);
select lives_ok(
  $$ select public.create_order_with_details('T1256-R1-A', 'T982', 1::smallint, 1::smallint, '9821', 300, 330, 'クレジットカード', jsonb_build_array(public.t1256_detail(1, 300)), 10::smallint) $$,
  'R1: 1 件目の注文を作れる（1 時間に 3 件まで）'
);
select lives_ok(
  $$ select public.create_order_with_details('T1256-R1-B', 'T982', 1::smallint, 1::smallint, '9821', 300, 330, 'クレジットカード', jsonb_build_array(public.t1256_detail(1, 300)), 10::smallint) $$,
  'R1: 2 件目の注文を作れる（1 時間に 3 件まで）'
);
select lives_ok(
  $$ select public.create_order_with_details('T1256-R1-C', 'T982', 1::smallint, 1::smallint, '9821', 300, 330, 'クレジットカード', jsonb_build_array(public.t1256_detail(1, 300)), 10::smallint) $$,
  'R1: 3 件目の注文を作れる（1 時間に 3 件まで）'
);
select throws_ok(
  $$ select public.create_order_with_details('T1256-R1-D', 'T982', 1::smallint, 1::smallint, '9821', 300, 330, 'クレジットカード', jsonb_build_array(public.t1256_detail(1, 300)), 10::smallint) $$,
  '54000', 'オーダーは、1時間で3回までです。',
  'R1: 1 時間に 4 件目の注文は 54000 で拒否される'
);

-- 検査の順: 入力の検証が先（上限に達した R1 が 11 点の注文を送ると、54000 ではなく ORD01）
select throws_ok(
  $$ select public.create_order_with_details('T1256-R1-E', 'T982', 1::smallint, 1::smallint, '9821', 3300, 3630, 'クレジットカード', jsonb_build_array(public.t1256_detail(11, 3300)), 10::smallint) $$,
  'ORD01', 'オーダーは10点まででお願いします。',
  'R1: 上限に達していても、11 点の注文は 54000 ではなく ORD01（点数の文言）で拒否される'
);

reset role;

select is(
  (select count(*)::int from public.orders where user_id = '00000000-0000-0000-0000-000000125601'),
  3,
  'R1: 拒否された 4 件目（と 11 点の注文）の行は残らず、orders は 3 件のまま'
);

-- ---------------------------------------------------------------------------
-- 2. 利用者ごとに数える: R1 が上限でも R2 は注文できる（1）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000125602","role":"authenticated"}', true);

select lives_ok(
  $$ select public.create_order_with_details('T1256-R2-A', 'T982', 1::smallint, 1::smallint, '9821', 300, 330, 'クレジットカード', jsonb_build_array(public.t1256_detail(1, 300)), 10::smallint) $$,
  'R2: R1 が上限に達していても、別の利用者は注文できる（利用者ごとに数える）'
);

-- ---------------------------------------------------------------------------
-- 3. 窓の外: 1 時間 1 秒前の注文 3 件は数えない（lives_ok 1 + is 1）
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000125603","role":"authenticated"}', true);

select lives_ok(
  $$ select public.create_order_with_details('T1256-R3-A', 'T982', 1::smallint, 1::smallint, '9821', 300, 330, 'クレジットカード', jsonb_build_array(public.t1256_detail(1, 300)), 10::smallint) $$,
  'R3: 1 時間 1 秒前の注文 3 件は窓の外なので、新しい注文を作れる'
);

reset role;

select is(
  (select count(*)::int from public.orders where user_id = '00000000-0000-0000-0000-000000125603'),
  4,
  'R3: 過去の 3 件と新しい 1 件で orders は 4 件'
);

-- ---------------------------------------------------------------------------
-- 4. 窓の境界: ちょうど 1 時間前の注文 3 件は数える（>=）（1）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000125604","role":"authenticated"}', true);

select throws_ok(
  $$ select public.create_order_with_details('T1256-R4-A', 'T982', 1::smallint, 1::smallint, '9821', 300, 330, 'クレジットカード', jsonb_build_array(public.t1256_detail(1, 300)), 10::smallint) $$,
  '54000', 'オーダーは、1時間で3回までです。',
  'R4: ちょうど 1 時間前の注文 3 件は窓の内側（>=）なので、注文は 54000 で拒否される'
);

-- ---------------------------------------------------------------------------
-- 5. 商品数の上限ちょうど（10 点）は通る（1）
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000125605","role":"authenticated"}', true);

select lives_ok(
  $$ select public.create_order_with_details('T1256-R5-A', 'T982', 1::smallint, 1::smallint, '9821', 3000, 3300, 'クレジットカード', jsonb_build_array(public.t1256_detail(10, 3000)), 10::smallint) $$,
  'R5: 1 明細・count 10（合計 10 点。上限ちょうど）の注文を作れる'
);

select * from finish();

rollback;
