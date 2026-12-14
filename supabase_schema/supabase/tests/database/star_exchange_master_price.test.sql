-- Issue #1257: use_star_points が、必要スターをマスタの値にし、失効済みのスターを使わないことのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261119100000_use_star_points_master_price.sql が適用済みであること。
--
-- 期待値は仕様（Issue #1257 の決定事項）から書いている:
--   - 消費するスターは、マスタ（star_rewards_exchange_items.points）の値。p_point_used が、NULL・0 以下・マスタと違う値は拒否
--   - 存在しない交換商品は拒否
--   - 失効済み（expiration_flag = true）のスターは、保有・消費の対象にしない
--   - 拒否のとき、残高・利用履歴は変わらない
begin;

create extension if not exists pgtap with schema extensions;

select plan(17);

-- F: 交換する利用者。202401 は失効していない 50、202402 は失効済みの 100
insert into auth.users (id, email)
values ('00000000-0000-0000-0000-0000001257f1', 'star-f-1257@example.test');

insert into public.star_rewards_exchange_items (short_name, name, points)
values
  ('テスト交換 1257', 'テスト交換商品 1257', 40),
  ('テスト高額 1257', 'テスト高額交換商品 1257', 90);

insert into public.star_aggregations (user_id, target_year_month, total_points, expiration_datetime, expiration_flag)
values
  ('00000000-0000-0000-0000-0000001257f1', '202401',  50, now() + interval '1 day', false),
  ('00000000-0000-0000-0000-0000001257f1', '202402', 100, now() - interval '1 day', true);

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001257f1","role":"authenticated"}', true);
set local role authenticated;

-- ---------------------------------------------------------------------------
-- 1. 拒否（残高・履歴は変わらない）
-- ---------------------------------------------------------------------------
select throws_like(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001257f1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1257'), 1) $$,
  '必要スターが交換商品の値と一致しません%',
  'マスタ（40）より少ない 1 を指定すると拒否される'
);

select throws_like(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001257f1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1257'), 0.04) $$,
  '必要スターが交換商品の値と一致しません%',
  '端数（0.04）を指定すると拒否される（0.0 に丸められた履歴が残らない）'
);

select throws_like(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001257f1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1257'), 40.1) $$,
  '必要スターが交換商品の値と一致しません%',
  'マスタ（40）より多い 40.1 を指定すると拒否される'
);

select throws_ok(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001257f1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1257'), null) $$,
  'P0001',
  'ポイント数は0より大きい値である必要があります',
  'NULL を指定すると拒否される'
);

select throws_ok(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001257f1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1257'), -40) $$,
  'P0001',
  'ポイント数は0より大きい値である必要があります',
  '負の値を指定すると拒否される'
);

select throws_ok(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001257f1', null, -1, 40) $$,
  'P0001',
  '交換商品が見つかりません',
  '存在しない交換商品は拒否される'
);

-- 失効済みの 100 があっても、使えるのは失効していない 50。90 の商品は、残高（50）が足りず拒否される
select throws_like(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001257f1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト高額 1257'), 90) $$,
  '利用可能なポイントが不足しています（利用可能: 50.0%',
  '失効済みの 100 は数えず、残高 50 では 90 の商品を交換できない'
);

reset role;

select is(
  (select count(*)::int from public.star_usage where user_id = '00000000-0000-0000-0000-0000001257f1'),
  0,
  '拒否のあと、star_usage の行は増えない'
);

select is(
  (select sum(total_points) from public.star_aggregations where user_id = '00000000-0000-0000-0000-0000001257f1'),
  150.0,
  '拒否のあと、残高（失効済みを含む合計）は変わらない'
);

-- ---------------------------------------------------------------------------
-- 2. 成功: マスタの 40 だけを、失効していない分から消費する
-- ---------------------------------------------------------------------------
set local role authenticated;

select isnt(
  public.use_star_points('00000000-0000-0000-0000-0000001257f1', null,
    (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1257'), 40),
  null::uuid,
  'マスタと同じ 40 を指定すると成功し、star_usage の id が返る'
);

reset role;

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001257f1' and target_year_month = '202401'),
  10.0,
  '失効していない 202401 が 50 から 10 になる'
);

select is(
  (select total_points from public.star_aggregations
    where user_id = '00000000-0000-0000-0000-0000001257f1' and target_year_month = '202402'),
  100.0,
  '失効済みの 202402 は 100 のまま（消費されない）'
);

select is(
  (select point_used from public.star_usage where user_id = '00000000-0000-0000-0000-0000001257f1'),
  40.0,
  'star_usage の point_used はマスタの 40'
);

-- 失効済みの 100 があっても、残り 10 では 40 を交換できない
set local role authenticated;

select throws_like(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001257f1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1257'), 40) $$,
  '利用可能なポイントが不足しています（利用可能: 10.0%',
  '失効済みの 100 を足しても、残り 10 では 40 を交換できない'
);

reset role;

select is(
  (select count(*)::int from public.star_usage where user_id = '00000000-0000-0000-0000-0000001257f1'),
  1,
  '2 回目の拒否のあとも、star_usage は 1 行のまま'
);

-- ---------------------------------------------------------------------------
-- 3. 関数の性質は変わらない
-- ---------------------------------------------------------------------------
select is(
  (select p.prosecdef from pg_proc p
    where p.oid = 'public.use_star_points(uuid, text, integer, numeric)'::regprocedure),
  true,
  'use_star_points は SECURITY DEFINER のまま'
);

select is(
  has_function_privilege('anon', 'public.use_star_points(uuid, text, integer, numeric)', 'EXECUTE'),
  false,
  'anon は use_star_points を実行できない'
);

select * from finish();
rollback;
