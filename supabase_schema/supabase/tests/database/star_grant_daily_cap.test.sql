-- Issue #1261: スター付与の 1 日あたりの上限（利用者ごと・日本時間・100 star）のテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261118100000_cap_daily_star_grant.sql が適用済みであること。
--
-- 期待値は仕様（Issue #1261 の決定事項）から書いている:
--   - 上限は、利用者ごとに、日本時間の 1 日で 100 star
--   - 超える注文は、残りだけを付与する。残りが 0 なら 0 star で記録する（再呼び出しで増えない）
--   - 日本時間の昨日の付与は、今日の合計に数えない。今日の 0 時ちょうどの付与は数える
--   - 他の利用者の付与は、数えない
begin;

create extension if not exists pgtap with schema extensions;

select plan(14);

-- A: 上限を超える利用者 / B: 他人 / C: 昨日の付与がある利用者 / D: 今日の 0 時ちょうどの付与がある利用者
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000001261a1', 'cap-a-1261@example.test'),
  ('00000000-0000-0000-0000-0000001261b1', 'cap-b-1261@example.test'),
  ('00000000-0000-0000-0000-0000001261c1', 'cap-c-1261@example.test'),
  ('00000000-0000-0000-0000-0000001261d1', 'cap-d-1261@example.test');

insert into public.prefectures (name) values ('テスト県 1261');

insert into public.stores (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude)
values
  ('T961', 'テスト店 1261', (select id from public.prefectures where name = 'テスト県 1261'),
   'テスト住所', '2020-01-01', 35.0, 139.0);

-- 注文（superuser で直接入れる）。金額は税込。A: 4500→75.0 / 3000→50.0 / 600→10.0。B: 6000→100.0
insert into public.orders
  (order_id, user_id, order_type, pickup_number, price_without_tax, price_with_tax,
   payment_method, tax_rate, store_number, usage, provided_status, created_at)
values
  ('T1261-A1', '00000000-0000-0000-0000-0000001261a1', 1, '9611', 4091, 4500, 'test', 10, 'T961', 1, 'pending', now()),
  ('T1261-A2', '00000000-0000-0000-0000-0000001261a1', 1, '9612', 2727, 3000, 'test', 10, 'T961', 1, 'pending', now()),
  ('T1261-A3', '00000000-0000-0000-0000-0000001261a1', 1, '9613',  545,  600, 'test', 10, 'T961', 1, 'pending', now()),
  ('T1261-B1', '00000000-0000-0000-0000-0000001261b1', 1, '9614', 5455, 6000, 'test', 10, 'T961', 1, 'pending', now()),
  ('T1261-C0', '00000000-0000-0000-0000-0000001261c1', 1, '9615', 5455, 6000, 'test', 10, 'T961', 1, 'pending', now() - interval '3 days'),
  ('T1261-C1', '00000000-0000-0000-0000-0000001261c1', 1, '9616', 5455, 6000, 'test', 10, 'T961', 1, 'pending', now()),
  ('T1261-D0', '00000000-0000-0000-0000-0000001261d1', 1, '9617', 3273, 3600, 'test', 10, 'T961', 1, 'pending', now() - interval '3 days'),
  ('T1261-D1', '00000000-0000-0000-0000-0000001261d1', 1, '9618', 5455, 6000, 'test', 10, 'T961', 1, 'pending', now());

-- C: 日本時間の今日の 0 時の 1 分前（昨日）に 100 star。D: 今日の 0 時ちょうどに 60 star
insert into public.star_acquisitions (user_id, order_id, category, acquired_points, created_at)
values
  ('00000000-0000-0000-0000-0000001261c1', 'T1261-C0', 2, 100,
   date_trunc('day', now() at time zone 'Asia/Tokyo') at time zone 'Asia/Tokyo' - interval '1 minute'),
  ('00000000-0000-0000-0000-0000001261d1', 'T1261-D0', 2, 60,
   date_trunc('day', now() at time zone 'Asia/Tokyo') at time zone 'Asia/Tokyo');

-- ---------------------------------------------------------------------------
-- A: 75.0 → 全額、50.0 → 残り 25.0 だけ、10.0 → 0 で記録
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001261a1","role":"authenticated"}', true);
set local role authenticated;

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001261a1', 'T1261-A1', 2::smallint)->>'status',
  'success',
  'A: 1 件目（75.0）は success'
);

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001261a1', 'T1261-A2', 2::smallint)->>'status',
  'success',
  'A: 2 件目（50.0 だが上限超過）も success を返す'
);

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001261a1', 'T1261-A3', 2::smallint)->>'status',
  'success',
  'A: 3 件目（上限に達した後）も success を返す'
);

reset role;

select is(
  (select acquired_points from public.star_acquisitions where order_id = 'T1261-A1'),
  75.0,
  'A: 1 件目は全額 75.0'
);

select is(
  (select acquired_points from public.star_acquisitions where order_id = 'T1261-A2'),
  25.0,
  'A: 2 件目は上限までの残り 25.0 だけ付与される（50.0 ではない）'
);

select is(
  (select acquired_points from public.star_acquisitions where order_id = 'T1261-A3'),
  0.0,
  'A: 3 件目は 0 star で記録される'
);

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001261a1' and target_year_month = to_char(now(), 'YYYYMM')),
  100.0,
  'A: 今月の合計は上限どおり 100.0'
);

-- 再呼び出し: 行も合計も増えない
set local role authenticated;
select public.handle_star_acquisition('00000000-0000-0000-0000-0000001261a1', 'T1261-A2', 2::smallint);
select public.handle_star_acquisition('00000000-0000-0000-0000-0000001261a1', 'T1261-A3', 2::smallint);
reset role;

select is(
  (select sum(acquired_points) from public.star_acquisitions where user_id = '00000000-0000-0000-0000-0000001261a1'),
  100.0,
  'A: 同じ注文の再呼び出しで、付与の合計は増えない'
);

-- ---------------------------------------------------------------------------
-- B: 他の利用者（A が上限に達していても、B は 100.0 を全額付与される）
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001261b1","role":"authenticated"}', true);
set local role authenticated;
select public.handle_star_acquisition('00000000-0000-0000-0000-0000001261b1', 'T1261-B1', 2::smallint);
reset role;

select is(
  (select acquired_points from public.star_acquisitions where order_id = 'T1261-B1'),
  100.0,
  'B: 他の利用者の付与は数えない（6000 円 = 100.0 を全額付与）'
);

-- ---------------------------------------------------------------------------
-- C: 昨日（日本時間）の 100 star は、今日の合計に数えない
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001261c1","role":"authenticated"}', true);
set local role authenticated;
select public.handle_star_acquisition('00000000-0000-0000-0000-0000001261c1', 'T1261-C1', 2::smallint);
reset role;

select is(
  (select acquired_points from public.star_acquisitions where order_id = 'T1261-C1'),
  100.0,
  'C: 日本時間の昨日の付与は数えず、今日は 100.0 を全額付与される'
);

-- ---------------------------------------------------------------------------
-- D: 日本時間の今日の 0 時ちょうどの 60 star は、今日の合計に数える（残り 40.0）
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001261d1","role":"authenticated"}', true);
set local role authenticated;
select public.handle_star_acquisition('00000000-0000-0000-0000-0000001261d1', 'T1261-D1', 2::smallint);
reset role;

select is(
  (select acquired_points from public.star_acquisitions where order_id = 'T1261-D1'),
  40.0,
  'D: 今日の 0 時ちょうどの付与は数え、残り 40.0 だけ付与される'
);

-- ---------------------------------------------------------------------------
-- 関数の性質は変わらない（SECURITY DEFINER・anon は実行できない）
-- ---------------------------------------------------------------------------
select is(
  (select p.prosecdef from pg_proc p
    where p.oid = 'public.handle_star_acquisition(uuid, character varying, smallint, numeric)'::regprocedure),
  true,
  'handle_star_acquisition は SECURITY DEFINER のまま'
);

select is(
  has_function_privilege('anon',
    'public.handle_star_acquisition(uuid, character varying, smallint, numeric)', 'EXECUTE'),
  false,
  'anon は handle_star_acquisition を実行できない'
);

select is(
  has_function_privilege('authenticated',
    'public.handle_star_acquisition(uuid, character varying, smallint, numeric)', 'EXECUTE'),
  true,
  'authenticated は handle_star_acquisition を実行できる'
);

select * from finish();
rollback;
