-- Issue #1116: use_star_points が、交換と同じトランザクションで e チケット（user_tickets）を発行することのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261120100000_use_star_points_issue_eticket.sql が適用済みであること。
--
-- 期待値は仕様（Issue #1116 の決定事項）から書いている:
--   - 交換に成功すると、user_tickets に 1 行（ticket_type = STAR_REWARD、definition_id = 交換商品の ID、未使用、
--     期限は交換から 90 日後）が発行される
--   - 交換が拒否されたとき（必要スターの不一致・残高不足）は、チケットは発行されない
--   - 発行されたチケットは、一覧の RPC（get_user_available_tickets）に、交換商品の名前つきで出る
--   - 他の利用者のチケットは増えない
begin;

create extension if not exists pgtap with schema extensions;

select plan(12);

-- G: 交換する利用者（スター 100）/ H: 他の利用者
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000001116a1', 'ticket-g-1116@example.test'),
  ('00000000-0000-0000-0000-0000001116b1', 'ticket-h-1116@example.test');

insert into public.star_rewards_exchange_items (short_name, name, points)
values
  ('テスト券 1116', 'テスト券交換商品 1116', 40),
  ('テスト高額券 1116', 'テスト高額券交換商品 1116', 500);

insert into public.star_aggregations (user_id, target_year_month, total_points, expiration_datetime)
values ('00000000-0000-0000-0000-0000001116a1', '202401', 100, now() + interval '1 day');

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001116a1","role":"authenticated"}', true);
set local role authenticated;

-- ---------------------------------------------------------------------------
-- 1. 拒否されたとき: チケットは発行されない
-- ---------------------------------------------------------------------------
select throws_like(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001116a1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト券 1116'), 1) $$,
  '必要スターが交換商品の値と一致しません%',
  '必要スターの不一致で拒否される'
);

select throws_like(
  $$ select public.use_star_points('00000000-0000-0000-0000-0000001116a1', null,
       (select id from public.star_rewards_exchange_items where short_name = 'テスト高額券 1116'), 500) $$,
  '利用可能なポイントが不足しています%',
  '残高不足で拒否される'
);

reset role;

select is(
  (select count(*)::int from public.user_tickets where user_id = '00000000-0000-0000-0000-0000001116a1'),
  0,
  '拒否のあと、チケットは 1 枚も発行されていない'
);

-- ---------------------------------------------------------------------------
-- 2. 成功: チケットが 1 枚発行される
-- ---------------------------------------------------------------------------
set local role authenticated;

select isnt(
  public.use_star_points('00000000-0000-0000-0000-0000001116a1', null,
    (select id from public.star_rewards_exchange_items where short_name = 'テスト券 1116'), 40),
  null::uuid,
  'マスタと同じ 40 で交換すると成功する'
);

reset role;

select is(
  (select count(*)::int from public.user_tickets where user_id = '00000000-0000-0000-0000-0000001116a1'),
  1,
  '交換のあと、チケットが 1 枚発行される'
);

select is(
  (select ticket_type from public.user_tickets where user_id = '00000000-0000-0000-0000-0000001116a1'),
  'STAR_REWARD',
  'ticket_type は STAR_REWARD'
);

select is(
  (select definition_id from public.user_tickets where user_id = '00000000-0000-0000-0000-0000001116a1'),
  (select id from public.star_rewards_exchange_items where short_name = 'テスト券 1116'),
  'definition_id は交換商品の ID'
);

select is(
  (select is_used from public.user_tickets where user_id = '00000000-0000-0000-0000-0000001116a1'),
  false,
  '発行されたチケットは未使用'
);

select ok(
  (select expired_at between now() + interval '89 days' and now() + interval '91 days'
     from public.user_tickets where user_id = '00000000-0000-0000-0000-0000001116a1'),
  '有効期限は、交換から 90 日後（89〜91 日の間）'
);

select is(
  (select count(*)::int from public.user_tickets where user_id = '00000000-0000-0000-0000-0000001116b1'),
  0,
  '他の利用者のチケットは増えない'
);

-- ---------------------------------------------------------------------------
-- 3. 一覧の RPC に、交換商品の名前つきで出る
-- ---------------------------------------------------------------------------
set local role authenticated;

select is(
  (select ticket_name from public.get_user_available_tickets('00000000-0000-0000-0000-0000001116a1')
    where ticket_type = 'STAR_REWARD'),
  'テスト券交換商品 1116',
  '発行されたチケットが、get_user_available_tickets に、交換商品の名前つきで出る'
);

reset role;

-- 利用者は、user_tickets に直接書けない（#1282）。発行は、この RPC だけを通る
set local role authenticated;

select throws_ok(
  $$ insert into public.user_tickets (user_id, ticket_type, definition_id, expired_at)
     values ('00000000-0000-0000-0000-0000001116a1', 'STAR_REWARD', 1, now() + interval '1 day') $$,
  '42501',
  null,
  '利用者は user_tickets に直接 INSERT できない'
);

reset role;

select * from finish();
rollback;
