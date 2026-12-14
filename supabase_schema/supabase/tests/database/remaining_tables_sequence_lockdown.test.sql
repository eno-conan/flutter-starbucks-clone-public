-- Issue #1277（PR B: 残りの 5 個）: 残りのシーケンスに、anon / authenticated の権限が無いことのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261110100000_revoke_sequence_privileges_on_remaining_tables.sql 適用後の状態そのままで通る
-- （一時の GRANT は足さない）。
--
-- 確認すること:
--   - stores・store_profiles・user_tickets・staff_schedules・star_rewards_exchange_items の各 id_seq に、
--     anon / authenticated の USAGE・SELECT・UPDATE の権限が無い
--   - nextval / setval / 値の直接の読み取りは、anon / authenticated のどちらでも、権限で 42501 になる
--   - user_tickets への INSERT（id を指定しない = 既定値の nextval を使う）は、authenticated では権限で 42501 になる
--     （#1282 でテーブルの INSERT 権限も外したので、メッセージはテーブルの権限になる。
--       シーケンスの権限が外れていることは、上の last_value の読み取りのテストで確かめる）
--   - stores の SELECT は authenticated、star_rewards_exchange_items の SELECT は anon が、できる（アプリが読む）
--   - 所有者と service_role は、star_rewards_exchange_items に INSERT できる（シーケンスの既定値 nextval が通る）
--   - service_role の USAGE 権限が、5 つとも残っている
--
-- 対象外: id を指定した user_tickets の INSERT は、シーケンスを使わないので、このテストの範囲外
-- （#1282 で、テーブルの権限とポリシーを閉じた。user_tickets_write_lockdown.test.sql が確かめる）。
begin;

create extension if not exists pgtap with schema extensions;

select plan(15);

-- 対象の 5 つのシーケンス
create temporary table t1277b_sequences (name text primary key) on commit drop;
insert into t1277b_sequences values
  ('stores_id_seq'), ('store_profiles_id_seq'), ('user_tickets_id_seq'),
  ('staff_schedules_id_seq'), ('star_rewards_exchange_items_id_seq');

-- ---------------------------------------------------------------------------
-- 1. 権限の定義（5 シーケンス × 2 ロール × 3 種類。違反が 0 件）（2）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from t1277b_sequences s
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['USAGE', 'SELECT', 'UPDATE']) p
    where has_sequence_privilege(r, format('public.%I', s.name), p)),
  0,
  '5 つのシーケンスとも、anon / authenticated に USAGE・SELECT・UPDATE の権限が無い'
);

select is(
  (select count(*)::int from t1277b_sequences s
    where to_regclass(format('public.%I', s.name)) is not null),
  5,
  '対象の 5 つのシーケンスが存在する（名前の変更で、上の検査が空振りしない）'
);

-- ---------------------------------------------------------------------------
-- 2. 実際に呼ぶと、権限で拒否される（anon 3 + authenticated 4 = 7）
-- ---------------------------------------------------------------------------
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ select nextval('public.stores_id_seq') $$,
  '42501', 'permission denied for sequence stores_id_seq',
  'anon の nextval は権限で拒否される'
);

select throws_ok(
  $$ select setval('public.store_profiles_id_seq', 1) $$,
  '42501', 'permission denied for sequence store_profiles_id_seq',
  'anon の setval は権限で拒否される'
);

select throws_ok(
  $$ select last_value from public.user_tickets_id_seq $$,
  '42501', 'permission denied for sequence user_tickets_id_seq',
  'anon は、シーケンスの値を直接読めない'
);

reset role;
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014b2","role":"authenticated"}', true);

select throws_ok(
  $$ select nextval('public.staff_schedules_id_seq') $$,
  '42501', 'permission denied for sequence staff_schedules_id_seq',
  'authenticated の nextval は権限で拒否される'
);

select throws_ok(
  $$ select setval('public.star_rewards_exchange_items_id_seq', 1) $$,
  '42501', 'permission denied for sequence star_rewards_exchange_items_id_seq',
  'authenticated の setval は権限で拒否される'
);

select throws_ok(
  $$ select last_value from public.stores_id_seq $$,
  '42501', 'permission denied for sequence stores_id_seq',
  'authenticated は、シーケンスの値を直接読めない'
);

select throws_ok(
  $$ insert into public.user_tickets (user_id, ticket_type, definition_id, expired_at)
     values ('00000000-0000-0000-0000-0000000014b2', 'STAR_REWARD', 1, now() + interval '30 days') $$,
  '42501', 'permission denied for table user_tickets',
  'authenticated が id を指定せずに user_tickets へ INSERT すると、権限で拒否される（#1282 以降は、テーブルの権限が先に検査される）'
);

-- ---------------------------------------------------------------------------
-- 3. 読み取りは、これまでどおりできる（アプリが読む）（2）
-- ---------------------------------------------------------------------------
select lives_ok(
  $$ select count(*) from public.stores $$,
  'authenticated は stores を SELECT できる'
);

reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select lives_ok(
  $$ select count(*) from public.star_rewards_exchange_items $$,
  'anon は star_rewards_exchange_items を SELECT できる'
);

-- ---------------------------------------------------------------------------
-- 4. 管理用の経路は壊れていない（所有者と service_role の INSERT で、シーケンスの既定値が通る）（4）
-- ---------------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', '', true);

select lives_ok(
  $$ insert into public.star_rewards_exchange_items (short_name, name, points)
     values ('T1277B', 'テスト交換商品 1277B（所有者）', 1) $$,
  '所有者は、シーケンスの既定値（nextval）を使って star_rewards_exchange_items に INSERT できる'
);

set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);

select lives_ok(
  $$ insert into public.star_rewards_exchange_items (short_name, name, points)
     values ('T1277B', 'テスト交換商品 1277B', 1) $$,
  'service_role は star_rewards_exchange_items に INSERT できる（シーケンスの権限が残っている）'
);

reset role;
select is(
  (select count(*)::int from t1277b_sequences s
    where has_sequence_privilege('service_role', format('public.%I', s.name), 'USAGE')),
  5,
  'service_role の USAGE 権限が、5 つとも残っている'
);

select is(
  (select count(*)::int from public.star_rewards_exchange_items where name like 'テスト交換商品 1277B%'),
  2,
  '所有者と service_role の INSERT が、どちらも反映されている'
);

select * from finish();

rollback;
