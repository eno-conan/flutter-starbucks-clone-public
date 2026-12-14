-- Issue #1295: cards の直接の書き込みが閉じていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261114100000_lock_down_cards_writes.sql 適用後の状態そのままで通る
-- （一時の GRANT・ポリシーは足さない）。
--
-- 確認すること:
--   - anon / authenticated に、書き込み系の権限が、テーブル単位・列単位とも無い。PUBLIC に権限が無い
--   - authenticated・anon の SELECT はある（anon の SELECT は残す方針）。service_role の SELECT・INSERT・UPDATE・DELETE は残る
--   - RLS は有効。INSERT・UPDATE・DELETE・ALL のポリシーが無く、SELECT のポリシーはちょうど 1 つ
--     （select_own_cards、roles は {authenticated}）
--   - REST 相当（set local role）の直接の INSERT（id の指定あり・なし）・UPDATE（balance・is_main）・DELETE・TRUNCATE は、権限で 42501
--   - authenticated は自分の行だけを SELECT できる。getMainCard と同じ条件（user_id で絞らない）で、自分のメインカード 1 行だけ返る
--   - anon は書き込めず、何も読めない
--   - service_role は INSERT・UPDATE・DELETE できる
begin;

create extension if not exists pgtap with schema extensions;

select plan(27);

-- テストデータ（rollback で消える）: 利用者 A・B と、それぞれのメインカード 1 枚
-- card_id は seed.sql（1234-5638-9012-3456 など）と重ならない番号にする
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000001295a1', 'lock-a-1295@example.test'),
  ('00000000-0000-0000-0000-0000001295b1', 'lock-b-1295@example.test');

insert into public.cards (card_id, user_id, card_name, balance, is_main)
values
  ('1295-0000-0000-0001', '00000000-0000-0000-0000-0000001295a1', 'テストカード A', 1000, true),
  ('1295-0000-0000-0002', '00000000-0000-0000-0000-0000001295b1', 'テストカード B', 2000, true);

-- ---------------------------------------------------------------------------
-- 1. 権限とポリシーの定義（10）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege(r, 'public.cards', p)),
  0,
  'anon / authenticated に、テーブル単位の書き込み系の権限（6 種類）が無い'
);

select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join pg_attribute a
    cross join unnest(array['INSERT', 'UPDATE', 'REFERENCES']) p
    where a.attrelid = 'public.cards'::regclass and a.attnum > 0 and not a.attisdropped
      and has_column_privilege(r, 'public.cards', a.attname, p)),
  0,
  'anon / authenticated に、列単位の INSERT・UPDATE・REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    where c.oid = 'public.cards'::regclass and a.grantee = 0),
  0,
  'PUBLIC に、cards の権限が無い'
);

select ok(
  has_table_privilege('authenticated', 'public.cards', 'SELECT'),
  'authenticated に SELECT の権限がある（アプリの getMainCard が読む）'
);

select ok(
  has_table_privilege('anon', 'public.cards', 'SELECT'),
  'anon に SELECT の権限が残っている（残す方針。ポリシーは TO authenticated なので、anon が読んでも行は見えない）'
);

select is(
  (select count(*)::int
     from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', 'public.cards', p)),
  4,
  'service_role の SELECT・INSERT・UPDATE・DELETE の権限が残っている'
);

select ok(
  (select c.relrowsecurity from pg_class c where c.oid = 'public.cards'::regclass),
  'cards の RLS が有効'
);

select ok(
  not exists (select 1 from pg_policies
               where schemaname = 'public' and tablename = 'cards'
                 and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')),
  'cards に書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが無い'
);

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'cards' and cmd = 'SELECT'),
  1,
  'cards の SELECT のポリシーは、ちょうど 1 つ'
);

select ok(
  (select roles = array['authenticated']::name[] from pg_policies
    where schemaname = 'public' and tablename = 'cards'
      and policyname = 'select_own_cards' and cmd = 'SELECT'),
  'select_own_cards の roles は {authenticated}'
);

-- ---------------------------------------------------------------------------
-- 2. authenticated の A は、直接の書き込みを権限で拒否される（6）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001295a1","role":"authenticated"}', true);

select throws_ok(
  $$ insert into public.cards (id, card_id, user_id, card_name, balance)
     values (gen_random_uuid(), '1295-0000-0000-0003', '00000000-0000-0000-0000-0000001295a1', '追加カード', 999999) $$,
  '42501', 'permission denied for table cards',
  'authenticated が id を指定して INSERT すると、権限で拒否される'
);

select throws_ok(
  $$ insert into public.cards (card_id, user_id, card_name)
     values ('1295-0000-0000-0003', '00000000-0000-0000-0000-0000001295a1', '番号を押さえるカード') $$,
  '42501', 'permission denied for table cards',
  'authenticated が id を指定せずに INSERT しても（未使用の card_id を押さえる操作）、権限で拒否される'
);

select throws_ok(
  $$ update public.cards set balance = 999999
      where user_id = '00000000-0000-0000-0000-0000001295a1' $$,
  '42501', 'permission denied for table cards',
  'authenticated は、自分の行の balance を UPDATE できない'
);

select throws_ok(
  $$ update public.cards set is_main = false
      where user_id = '00000000-0000-0000-0000-0000001295a1' $$,
  '42501', 'permission denied for table cards',
  'authenticated は、自分の行の is_main を UPDATE できない'
);

select throws_ok(
  $$ delete from public.cards
      where user_id = '00000000-0000-0000-0000-0000001295a1' $$,
  '42501', 'permission denied for table cards',
  'authenticated は、自分の行を DELETE できない'
);

select throws_ok(
  $$ truncate public.cards $$,
  '42501', 'permission denied for table cards',
  'authenticated は TRUNCATE できない'
);

-- ---------------------------------------------------------------------------
-- 3. authenticated の A は、自分の行だけ読める（3）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int from public.cards
    where user_id = '00000000-0000-0000-0000-0000001295a1'),
  1,
  'authenticated の A は、自分の行を 1 件 SELECT できる'
);

select is(
  (select count(*)::int from public.cards
    where user_id = '00000000-0000-0000-0000-0000001295b1'),
  0,
  'authenticated の A は、B の行を SELECT できない'
);

-- getMainCard（.eq('is_main', true).maybeSingle()）と同じ。user_id で絞らず RLS に頼る
select results_eq(
  $$ select card_id from public.cards where is_main = true $$,
  $$ values ('1295-0000-0000-0001'::text) $$,
  'getMainCard と同じ条件（user_id で絞らない）で、A のメインカード 1 行だけ返る（maybeSingle が失敗しない）'
);

-- ---------------------------------------------------------------------------
-- 4. anon は、直接の書き込みを拒否され、何も読めない（4）
-- ---------------------------------------------------------------------------
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ insert into public.cards (card_id, user_id, card_name)
     values ('1295-0000-0000-0003', '00000000-0000-0000-0000-0000001295a1', '匿名の追加') $$,
  '42501', 'permission denied for table cards',
  'anon は INSERT できない'
);

select throws_ok(
  $$ update public.cards set balance = 999999 $$,
  '42501', 'permission denied for table cards',
  'anon は UPDATE できない'
);

select throws_ok(
  $$ delete from public.cards $$,
  '42501', 'permission denied for table cards',
  'anon は DELETE できない'
);

select is(
  (select count(*)::int from public.cards),
  0,
  'anon は、cards の行を 1 件も SELECT できない'
);

-- ---------------------------------------------------------------------------
-- 5. service_role は、書き込める（管理用の経路は壊れていない）（3）
-- ---------------------------------------------------------------------------
reset role;
set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);

select lives_ok(
  $$ insert into public.cards (card_id, user_id, card_name, balance)
     values ('1295-0000-0000-0003', '00000000-0000-0000-0000-0000001295a1', '管理者の追加', 500) $$,
  'service_role は INSERT できる'
);

select lives_ok(
  $$ update public.cards set balance = 1500
      where card_id = '1295-0000-0000-0001' $$,
  'service_role は balance を UPDATE できる'
);

select lives_ok(
  $$ delete from public.cards where card_id = '1295-0000-0000-0003' $$,
  'service_role は DELETE できる'
);

-- 退会（auth.users の削除）で cards が連鎖して消える（外部キーの CASCADE は所有者の権限で動き、REVOKE の影響を受けない）
reset role;
delete from auth.users where id = '00000000-0000-0000-0000-0000001295b1';
select is(
  (select count(*)::int from public.cards where user_id = '00000000-0000-0000-0000-0000001295b1'),
  0,
  'auth.users の削除で、その利用者のカードが連鎖して消える（CASCADE が REVOKE で壊れていない）'
);

select * from finish();

rollback;
