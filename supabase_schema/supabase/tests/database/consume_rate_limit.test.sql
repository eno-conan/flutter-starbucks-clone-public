-- Issue #1146: consume_rate_limit RPC のテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
begin;

create extension if not exists pgtap with schema extensions;

select plan(10);

-- ---------------------------------------------------------------------------
-- 1. service_role: 上限までは true、超えると false（超過分は記録しない）
-- ---------------------------------------------------------------------------
set local role service_role;

select is(public.consume_rate_limit('test:key-a', 3, 300), true,  '1 回目は許可');
select is(public.consume_rate_limit('test:key-a', 3, 300), true,  '2 回目は許可');
select is(public.consume_rate_limit('test:key-a', 3, 300), true,  '3 回目は許可（上限ちょうど）');
select is(public.consume_rate_limit('test:key-a', 3, 300), false, '4 回目は拒否');

select is(
  (select count(*)::int from public.email_check_rate_limits where ip_hash = 'test:key-a'),
  3,
  '拒否したリクエストは記録しない'
);

select is(public.consume_rate_limit('test:key-b', 3, 300), true, '別のキーは独立して数える');

-- ---------------------------------------------------------------------------
-- 2. ウィンドウ外の古い行は数えない
-- ---------------------------------------------------------------------------
reset role;
insert into public.email_check_rate_limits (ip_hash, created_at)
select 'test:key-c', now() - interval '10 minutes' from generate_series(1, 5);
set local role service_role;

select is(public.consume_rate_limit('test:key-c', 3, 300), true, '5 分より古い行は数えない');

-- ---------------------------------------------------------------------------
-- 3. 不正な引数は例外
-- ---------------------------------------------------------------------------
select throws_ok(
  $$select public.consume_rate_limit('', 3, 300)$$,
  '22023',
  null,
  '空のキーは拒否'
);

-- ---------------------------------------------------------------------------
-- 4. anon / authenticated は呼べない
-- ---------------------------------------------------------------------------
set local role anon;
select throws_ok(
  $$select public.consume_rate_limit('test:key-x', 3, 300)$$,
  '42501',
  null,
  'anon は実行できない'
);

set local role authenticated;
select throws_ok(
  $$select public.consume_rate_limit('test:key-x', 3, 300)$$,
  '42501',
  null,
  'authenticated は実行できない'
);

select * from finish();
rollback;
