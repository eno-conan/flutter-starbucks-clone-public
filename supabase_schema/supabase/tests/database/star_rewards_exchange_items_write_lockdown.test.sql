-- Issue #1292: star_rewards_exchange_items の直接の書き込みが閉じていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261113100000_lock_down_star_rewards_exchange_items_writes.sql 適用後の状態そのままで通る
-- （一時の GRANT・ポリシーは足さない）。
--
-- 確認すること:
--   - anon / authenticated に、書き込み系の権限が、テーブル単位・列単位とも無い。PUBLIC に権限が無い
--   - authenticated・anon の SELECT の権限はある（ポリシーが TO public の公開マスタ）
--   - service_role の権限（SELECT・INSERT・UPDATE・DELETE とシーケンスの USAGE）は残る。RLS は有効
--   - INSERT・UPDATE・DELETE・ALL のポリシーが無く、SELECT のポリシーはちょうど 1 つ（roles は {public}）
--   - REST 相当（set local role）の直接の INSERT（id の指定あり・なし）・UPDATE（points）・DELETE・TRUNCATE は、権限で 42501
--   - authenticated・anon は交換商品を読める。RPC get_user_available_tickets は、JOIN した商品名を返す
--     （LEFT JOIN なので、件数だけでは SELECT の権限が無くても通ってしまう。商品名で確かめる）
--   - 所有者と service_role は INSERT・UPDATE・DELETE できる（管理用の経路は壊れていない）
--
-- kv_store_aac956c6 のテストは書かない。この表はリポジトリに作成マイグレーションが無く、
-- ローカルと CI の DB には存在しないため（マイグレーション 20261113110000 は、表が無ければ何もしない）。
begin;

create extension if not exists pgtap with schema extensions;

select plan(28);

-- テストデータ（rollback で消える）: 交換商品 1 行と、利用者 1 人の未使用チケット 1 件
insert into auth.users (id, email)
values ('00000000-0000-0000-0000-0000001292a1', 'lock-a-1292@example.test');

insert into public.star_rewards_exchange_items (short_name, name, points)
values ('テスト交換 1292', 'テスト交換商品 1292', 1);

insert into public.user_tickets (user_id, ticket_type, definition_id, expired_at)
values ('00000000-0000-0000-0000-0000001292a1', 'STAR_REWARD',
        (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1292'),
        now() + interval '30 days');

-- ---------------------------------------------------------------------------
-- 1. 権限とポリシーの定義（12）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege(r, 'public.star_rewards_exchange_items', p)),
  0,
  'anon / authenticated に、テーブル単位の書き込み系の権限（6 種類）が無い'
);

select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join pg_attribute a
    cross join unnest(array['INSERT', 'UPDATE', 'REFERENCES']) p
    where a.attrelid = 'public.star_rewards_exchange_items'::regclass and a.attnum > 0 and not a.attisdropped
      and has_column_privilege(r, 'public.star_rewards_exchange_items', a.attname, p)),
  0,
  'anon / authenticated に、列単位の INSERT・UPDATE・REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    where c.oid = 'public.star_rewards_exchange_items'::regclass and a.grantee = 0),
  0,
  'PUBLIC に、star_rewards_exchange_items の権限が無い'
);

select ok(
  has_table_privilege('anon', 'public.star_rewards_exchange_items', 'SELECT'),
  'anon に SELECT の権限がある（ポリシーが TO public の公開マスタ）'
);

select ok(
  has_table_privilege('authenticated', 'public.star_rewards_exchange_items', 'SELECT'),
  'authenticated に SELECT の権限がある（RPC get_user_available_tickets が JOIN して読む）'
);

select is(
  (select count(*)::int
     from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', 'public.star_rewards_exchange_items', p)),
  4,
  'service_role の SELECT・INSERT・UPDATE・DELETE の権限が残っている'
);

select ok(
  has_sequence_privilege('service_role', 'public.star_rewards_exchange_items_id_seq', 'USAGE'),
  'service_role に star_rewards_exchange_items_id_seq の USAGE の権限が残っている'
);

select ok(
  (select c.relrowsecurity from pg_class c where c.oid = 'public.star_rewards_exchange_items'::regclass),
  'star_rewards_exchange_items の RLS が有効'
);

select ok(
  not exists (select 1 from pg_policies
               where schemaname = 'public' and tablename = 'star_rewards_exchange_items'
                 and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')),
  'star_rewards_exchange_items に書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが無い'
);

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'star_rewards_exchange_items' and cmd = 'SELECT'),
  1,
  'star_rewards_exchange_items の SELECT のポリシーは、ちょうど 1 つ'
);

select ok(
  (select roles = array['public']::name[] from pg_policies
    where schemaname = 'public' and tablename = 'star_rewards_exchange_items'
      and policyname = 'star_rewards_exchange_items_select_policy' and cmd = 'SELECT'),
  'star_rewards_exchange_items_select_policy の roles は {public}'
);

select ok(
  (select qual = 'true' from pg_policies
    where schemaname = 'public' and tablename = 'star_rewards_exchange_items'
      and policyname = 'star_rewards_exchange_items_select_policy' and cmd = 'SELECT'),
  'star_rewards_exchange_items_select_policy の条件は USING (true)'
);

-- ---------------------------------------------------------------------------
-- 2. authenticated は、直接の書き込みを権限で拒否され、読み取りはできる（7）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001292a1","role":"authenticated"}', true);

select throws_ok(
  $$ insert into public.star_rewards_exchange_items (id, short_name, name, points)
     values (900001, 'テスト交換 1292 x', 'テスト交換商品 1292 x', 1) $$,
  '42501', 'permission denied for table star_rewards_exchange_items',
  'authenticated が id を指定して INSERT すると、権限で拒否される'
);

select throws_ok(
  $$ insert into public.star_rewards_exchange_items (short_name, name, points)
     values ('テスト交換 1292 y', 'テスト交換商品 1292 y', 1) $$,
  '42501', 'permission denied for table star_rewards_exchange_items',
  'authenticated が id を指定せずに INSERT しても、権限で拒否される'
);

select throws_ok(
  $$ update public.star_rewards_exchange_items set points = 0
      where short_name = 'テスト交換 1292' $$,
  '42501', 'permission denied for table star_rewards_exchange_items',
  'authenticated は、points を UPDATE できない'
);

select throws_ok(
  $$ delete from public.star_rewards_exchange_items
      where short_name = 'テスト交換 1292' $$,
  '42501', 'permission denied for table star_rewards_exchange_items',
  'authenticated は DELETE できない'
);

select throws_ok(
  $$ truncate public.star_rewards_exchange_items $$,
  '42501', 'permission denied for table star_rewards_exchange_items',
  'authenticated は TRUNCATE できない'
);

select is(
  (select count(*)::int from public.star_rewards_exchange_items where short_name = 'テスト交換 1292'),
  1,
  'authenticated は、交換商品を SELECT できる'
);

select is(
  (select ticket_name from public.get_user_available_tickets('00000000-0000-0000-0000-0000001292a1')),
  'テスト交換商品 1292',
  'authenticated が RPC get_user_available_tickets を呼ぶと、JOIN した交換商品の名前が返る'
);

-- ---------------------------------------------------------------------------
-- 3. anon は、直接の書き込みを拒否され、読み取りはできる（5）
-- ---------------------------------------------------------------------------
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ insert into public.star_rewards_exchange_items (short_name, name, points)
     values ('テスト交換 1292 z', 'テスト交換商品 1292 z', 1) $$,
  '42501', 'permission denied for table star_rewards_exchange_items',
  'anon は INSERT できない'
);

select throws_ok(
  $$ update public.star_rewards_exchange_items set points = 0 $$,
  '42501', 'permission denied for table star_rewards_exchange_items',
  'anon は UPDATE できない'
);

select throws_ok(
  $$ delete from public.star_rewards_exchange_items $$,
  '42501', 'permission denied for table star_rewards_exchange_items',
  'anon は DELETE できない'
);

select throws_ok(
  $$ truncate public.star_rewards_exchange_items $$,
  '42501', 'permission denied for table star_rewards_exchange_items',
  'anon は TRUNCATE できない'
);

select is(
  (select count(*)::int from public.star_rewards_exchange_items where short_name = 'テスト交換 1292'),
  1,
  'anon は、交換商品を SELECT できる（ポリシーが TO public）'
);

-- ---------------------------------------------------------------------------
-- 4. 所有者と service_role は、書き込める（管理用の経路は壊れていない）（4）
-- ---------------------------------------------------------------------------
reset role;

select lives_ok(
  $$ insert into public.star_rewards_exchange_items (short_name, name, points)
     values ('テスト交換 1292 own', 'テスト交換商品 1292 own', 1) $$,
  '所有者は、star_rewards_exchange_items に INSERT できる（seed と同じ）'
);

set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);

select lives_ok(
  $$ insert into public.star_rewards_exchange_items (short_name, name, points)
     values ('テスト交換 1292 svc', 'テスト交換商品 1292 svc', 1) $$,
  'service_role は、id を指定せずに INSERT できる（シーケンスの権限が残っている）'
);

select lives_ok(
  $$ update public.star_rewards_exchange_items set points = 2
      where short_name = 'テスト交換 1292 svc' $$,
  'service_role は UPDATE できる'
);

select lives_ok(
  $$ delete from public.star_rewards_exchange_items where short_name = 'テスト交換 1292 svc' $$,
  'service_role は DELETE できる'
);

reset role;

select * from finish();

rollback;
