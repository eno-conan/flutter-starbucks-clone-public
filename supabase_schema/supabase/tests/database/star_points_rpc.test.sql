-- Issue #1249: スターの付与・消費の RPC（handle_star_acquisition・use_star_points）のテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261105120000_server_side_star_grant_and_lock_down_star_writes.sql 適用後の状態そのままで通る。
--
-- 期待値は仕様（Issue #1249 の決定事項）から書いている:
--   - 付与ポイント = trunc(税込金額 / 60.0, 1)。クライアントの p_acquired_points は無視する
--   - p_category は 2 だけ。注文は本人のもので、作成から 24 時間以内のものだけ
--   - 同じ (order_id, category) の 2 回目は、行も集計も増やさない
--   - use_star_points は本人だけ（他人・未ログインは 42501）。p_order_id は無視して NULL で保存する
begin;

create extension if not exists pgtap with schema extensions;

select plan(43);

-- テストデータ（rollback で消える）
-- A: 付与の利用者 / B: 他人 / C: 例外の経路 / D: スター消費の利用者 / E: D から見た他人
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000001249a1', 'star-a-1249@example.test'),
  ('00000000-0000-0000-0000-0000001249b1', 'star-b-1249@example.test'),
  ('00000000-0000-0000-0000-0000001249c1', 'star-c-1249@example.test'),
  ('00000000-0000-0000-0000-0000001249d1', 'star-d-1249@example.test'),
  ('00000000-0000-0000-0000-0000001249e1', 'star-e-1249@example.test');

insert into public.prefectures (name) values ('テスト県 1249');

insert into public.stores (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude)
values
  ('T981', 'テスト店 1249', (select id from public.prefectures where name = 'テスト県 1249'),
   'テスト住所', '2020-01-01', 35.0, 139.0);

-- 注文（superuser で直接入れる）。金額は税込
insert into public.orders
  (order_id, user_id, order_type, pickup_number, price_without_tax, price_with_tax,
   payment_method, tax_rate, store_number, usage, provided_status, created_at)
values
  ('T1249-A1',  '00000000-0000-0000-0000-0000001249a1', 1, '9801', 910, 1000, 'test', 10, 'T981', 1, 'pending', now()),
  ('T1249-A2',  '00000000-0000-0000-0000-0000001249a1', 1, '9802', 545,  600, 'test', 10, 'T981', 1, 'pending', now()),
  ('T1249-A3',  '00000000-0000-0000-0000-0000001249a1', 1, '9803', 109,  120, 'test', 10, 'T981', 1, 'pending', now()),
  ('T1249-ADEF','00000000-0000-0000-0000-0000001249a1', 1, '9804', 273,  300, 'test', 10, 'T981', 1, 'pending', now()),
  ('T1249-AOLD','00000000-0000-0000-0000-0000001249a1', 1, '9805', 910, 1000, 'test', 10, 'T981', 1, 'pending',
   now() - interval '25 hours'),
  ('T1249-B1',  '00000000-0000-0000-0000-0000001249b1', 1, '9806', 910, 1000, 'test', 10, 'T981', 1, 'pending', now()),
  ('T1249-C1',  '00000000-0000-0000-0000-0000001249c1', 1, '9807', 910, 1000, 'test', 10, 'T981', 1, 'pending', now());

-- 交換商品
insert into public.star_rewards_exchange_items (short_name, name, points)
values
  ('テスト交換 1249', 'テスト交換商品 1249', 15),
  ('テスト高額 1249', 'テスト高額交換商品 1249', 100);

-- 消費の利用者: D は 202401 に 10、202402 に 20。E は 202402 に 7
insert into public.star_aggregations (user_id, target_year_month, total_points, expiration_datetime)
values
  ('00000000-0000-0000-0000-0000001249d1', '202401', 10, now()),
  ('00000000-0000-0000-0000-0000001249d1', '202402', 20, now()),
  ('00000000-0000-0000-0000-0000001249e1', '202402',  7, now());

-- ---------------------------------------------------------------------------
-- 1. handle_star_acquisition: 本人の注文の付与（クライアントの 99999 は無視される）
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001249a1","role":"authenticated"}', true);
set local role authenticated;

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001249a1', 'T1249-A1', 2::smallint, 99999)->>'status',
  'success',
  '本人の注文に p_acquired_points=99999 を付けて呼ぶと success'
);

reset role;

select is(
  (select acquired_points from public.star_acquisitions where order_id = 'T1249-A1' and category = 2),
  16.6,
  'star_acquisitions の付与は trunc(1000/60.0,1)=16.6（99999 ではない）'
);

select is(
  (select count(*)::int from public.star_acquisitions where order_id = 'T1249-A1'),
  1,
  'star_acquisitions に 1 行できる'
);

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249a1'
      and target_year_month = to_char(now(), 'YYYYMM')),
  16.6,
  '今月の star_aggregations に 16.6 が入る'
);

-- 2 回目
set local role authenticated;

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001249a1', 'T1249-A1', 2::smallint, 99999)->>'status',
  'success',
  '同じ注文の 2 回目も success を返す'
);

reset role;

select is(
  (select count(*)::int from public.star_acquisitions where order_id = 'T1249-A1'),
  1,
  '2 回目で star_acquisitions の行は増えない'
);

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249a1'
      and target_year_month = to_char(now(), 'YYYYMM')),
  16.6,
  '2 回目で今月の合計は変わらない'
);

-- 2 つ目の注文: 600/60 = 10.0 が加算される
set local role authenticated;
select public.handle_star_acquisition('00000000-0000-0000-0000-0000001249a1', 'T1249-A2', 2::smallint, 1);
reset role;

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249a1'
      and target_year_month = to_char(now(), 'YYYYMM')),
  26.6,
  '2 つ目の注文（600 円=10.0）が合計に加算される（16.6 + 10.0）'
);

-- p_acquired_points を省略（DEFAULT）: 300/60 = 5.0
set local role authenticated;

select is(
  public.handle_star_acquisition(
    p_user_id := '00000000-0000-0000-0000-0000001249a1', p_order_id := 'T1249-ADEF')->>'status',
  'success',
  'p_category・p_acquired_points を省略した呼び出しが成功する'
);

reset role;

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249a1'
      and target_year_month = to_char(now(), 'YYYYMM')),
  31.6,
  '省略した呼び出しの付与（300 円=5.0）が合計に加算される'
);

-- ---------------------------------------------------------------------------
-- 2. handle_star_acquisition: 拒否（戻り値は error。行も合計も増えない）
-- ---------------------------------------------------------------------------
set local role authenticated;

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001249a1', 'T1249-B1', 2::smallint, 100)->>'status',
  'error',
  '他人の注文は error'
);

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001249a1', 'T1249-NOPE', 2::smallint, 100)->>'status',
  'error',
  '存在しない order_id は error'
);

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001249b1', 'T1249-A3', 2::smallint, 100)->>'status',
  'error',
  'p_user_id が auth.uid() と違うと error（他人の user_id で自分の注文）'
);

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001249a1', 'T1249-A3', 1::smallint, 100)->>'status',
  'error',
  'category 1 は error'
);

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001249a1', 'T1249-A3', 3::smallint, 100)->>'status',
  'error',
  'category 3 は error'
);

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001249a1', 'T1249-AOLD', 2::smallint, 100)->>'status',
  'error',
  '作成から 24 時間より前の注文は error'
);

reset role;

select is(
  (select count(*)::int from public.star_acquisitions
    where order_id in ('T1249-B1', 'T1249-NOPE', 'T1249-A3', 'T1249-AOLD')),
  0,
  '拒否された呼び出しでは star_acquisitions の行が増えない'
);

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249a1'
      and target_year_month = to_char(now(), 'YYYYMM')),
  31.6,
  '拒否された呼び出しでは今月の合計が変わらない'
);

select is(
  (select count(*)::int from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249b1'),
  0,
  '他人（B）の集計の行は作られない'
);

-- 未ログイン（authenticated だが sub が無い = auth.uid() が NULL）
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001249a1', 'T1249-A3', 2::smallint, 100)->>'status',
  'error',
  'auth.uid() が NULL のときは error'
);

reset role;

-- ---------------------------------------------------------------------------
-- 3. handle_star_acquisition: 例外時は固定の文言（sqlerrm を返さない）
--    集計の INSERT が必ず失敗するよう、テスト内だけ制約を足す
-- ---------------------------------------------------------------------------
alter table public.star_aggregations
  add constraint t1249_force_fail check (total_points < 0) not valid;

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001249c1","role":"authenticated"}', true);
set local role authenticated;

select is(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001249c1', 'T1249-C1', 2::smallint, 100)->>'message',
  'スターの付与に失敗しました',
  '内部で例外が起きたときは固定の文言を返す（例外を投げない）'
);

select ok(
  public.handle_star_acquisition('00000000-0000-0000-0000-0000001249c1', 'T1249-C1', 2::smallint, 100)->>'message'
    not like '%t1249_force_fail%',
  'message に制約名など sqlerrm の文言が含まれない'
);

reset role;

select is(
  (select count(*)::int from public.star_acquisitions where order_id = 'T1249-C1'),
  0,
  '例外時は star_acquisitions の挿入も取り消される'
);

alter table public.star_aggregations drop constraint t1249_force_fail;

-- ---------------------------------------------------------------------------
-- 4. handle_star_acquisition: anon・関数の定義
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;

select throws_ok(
  $$ select public.handle_star_acquisition('00000000-0000-0000-0000-0000001249a1', 'T1249-A3', 2::smallint, 100) $$,
  '42501',
  'permission denied for function handle_star_acquisition',
  'anon は handle_star_acquisition を EXECUTE できない'
);

reset role;

select ok(
  (select prosecdef from pg_proc
    where oid = 'public.handle_star_acquisition(uuid, varchar, smallint, numeric)'::regprocedure),
  'handle_star_acquisition は SECURITY DEFINER'
);

select ok(
  exists (select 1 from pg_proc p, unnest(p.proconfig) c
           where p.oid = 'public.handle_star_acquisition(uuid, varchar, smallint, numeric)'::regprocedure
             and c like 'search_path=%'),
  'handle_star_acquisition は search_path が固定されている'
);

-- ---------------------------------------------------------------------------
-- 5. use_star_points: 期限の近い順の消費（D: 202401=10, 202402=20 から 15 を使う）
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001249d1","role":"authenticated"}', true);
set local role authenticated;

select isnt(
  public.use_star_points('00000000-0000-0000-0000-0000001249d1', 'T1249-ignored',
    (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1249'), 15),
  null::uuid,
  '15 を使うと star_usage の id（uuid）が返る'
);

reset role;

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249d1' and target_year_month = '202401'),
  0.0,
  '期限の近い 202401 が先に 0 になる'
);

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249d1' and target_year_month = '202402'),
  15.0,
  '残りは 202402 から引かれて 15（20 - 5）'
);

select is(
  (select count(*)::int from public.star_usage
    where user_id = '00000000-0000-0000-0000-0000001249d1'
      and point_used = 15
      and exchange_item_id = (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1249')
      and order_id is null),
  1,
  'star_usage に point_used=15・exchange_item_id あり・order_id が NULL の行が 1 つ'
);

-- ---------------------------------------------------------------------------
-- 6. use_star_points: 拒否（何も変わらない）
-- ---------------------------------------------------------------------------
set local role authenticated;

select throws_like(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001249d1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト高額 1249'), 100) $$,
  '利用可能なポイントが不足しています%',
  '残高より多く使うと例外（不足）'
);

select throws_ok(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001249d1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1249'), 0) $$,
  'P0001',
  'ポイント数は0より大きい値である必要があります',
  '0 を使うと例外'
);

select throws_ok(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001249d1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1249'), -1) $$,
  'P0001',
  'ポイント数は0より大きい値である必要があります',
  '負の値を使うと例外'
);

select throws_ok(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001249e1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1249'), 5) $$,
  '42501',
  'ユーザーが認証されていません',
  '他人（E）の p_user_id は 42501'
);

reset role;

select is(
  (select sum(total_points) from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249d1'),
  15.0,
  '拒否のあと D の残高は変わらない'
);

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001249e1' and target_year_month = '202402'),
  7.0,
  '他人（E）の行は変わらない'
);

select is(
  (select count(*)::int from public.star_usage where user_id = '00000000-0000-0000-0000-0000001249d1'),
  1,
  '拒否のあと star_usage の行は増えない'
);

-- ---------------------------------------------------------------------------
-- 7. use_star_points: 古いアプリが 'order_id' を送っても成功し、order_id は NULL で保存
-- ---------------------------------------------------------------------------
set local role authenticated;

select isnt(
  public.use_star_points('00000000-0000-0000-0000-0000001249d1', 'order_id',
    (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1249'), 15),
  null::uuid,
  '古いアプリが p_order_id=order_id を送っても成功する'
);

reset role;

select is(
  (select count(*)::int from public.star_usage
    where user_id = '00000000-0000-0000-0000-0000001249d1' and point_used = 15 and order_id is null),
  2,
  'star_usage.order_id は NULL で保存される（5 の 1 件と、この 1 件）'
);

-- ---------------------------------------------------------------------------
-- 8. use_star_points: 未ログイン・anon・関数の定義
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;

select throws_ok(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001249d1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1249'), 1) $$,
  '42501',
  'ユーザーが認証されていません',
  'auth.uid() が NULL のときは 42501'
);

reset role;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;

select throws_ok(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001249d1', null, 1, 1) $$,
  '42501',
  'permission denied for function use_star_points',
  'anon は use_star_points を EXECUTE できない'
);

reset role;

select ok(
  (select prosecdef from pg_proc
    where oid = 'public.use_star_points(uuid, text, integer, numeric)'::regprocedure),
  'use_star_points は SECURITY DEFINER'
);

select ok(
  exists (select 1 from pg_proc p, unnest(p.proconfig) c
           where p.oid = 'public.use_star_points(uuid, text, integer, numeric)'::regprocedure
             and c like 'search_path=%'),
  'use_star_points は search_path が固定されている'
);

select * from finish();

rollback;
