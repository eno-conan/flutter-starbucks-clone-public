-- Issue #1282: user_tickets の直接の書き込みが閉じていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261111100000_lock_down_user_tickets_writes.sql 適用後の状態そのままで通る
-- （一時の GRANT・ポリシーは足さない）。
--
-- 確認すること:
--   - anon / authenticated に、書き込み系の権限が、テーブル単位・列単位とも無い。PUBLIC に権限が無い。authenticated の SELECT はある
--   - service_role の権限（SELECT・INSERT・UPDATE・DELETE とシーケンスの USAGE）は残る。RLS は有効
--   - INSERT・UPDATE・DELETE・ALL のポリシーが無く、SELECT のポリシーはちょうど 1 つ（roles は {authenticated}）
--   - REST 相当（set local role）の直接の INSERT（id の指定あり・なし）・UPDATE・DELETE・TRUNCATE は、権限で 42501
--   - authenticated は自分の行だけを SELECT でき、他人の行は見えない。anon は何も見えない
--   - RPC get_user_available_tickets は、自分の引数では 1 行、他人の引数では 0 行を返す
--   - service_role は INSERT・UPDATE（トリガーで used_at が入る）・DELETE できる
begin;

create extension if not exists pgtap with schema extensions;

select plan(28);

-- テストデータ（rollback で消える）: 利用者 A・B と、それぞれの未使用チケット 1 件
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000001282a1', 'lock-a-1282@example.test'),
  ('00000000-0000-0000-0000-0000001282b1', 'lock-b-1282@example.test');

insert into public.star_rewards_exchange_items (short_name, name, points)
values ('テスト交換 1282', 'テスト交換商品 1282', 1);

insert into public.user_tickets (user_id, ticket_type, definition_id, expired_at)
values
  ('00000000-0000-0000-0000-0000001282a1', 'STAR_REWARD',
   (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1282'),
   now() + interval '30 days'),
  ('00000000-0000-0000-0000-0000001282b1', 'STAR_REWARD',
   (select id from public.star_rewards_exchange_items where short_name = 'テスト交換 1282'),
   now() + interval '30 days');

-- ---------------------------------------------------------------------------
-- 1. 権限とポリシーの定義（10）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege(r, 'public.user_tickets', p)),
  0,
  'anon / authenticated に、テーブル単位の書き込み系の権限（6 種類）が無い'
);

select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join pg_attribute a
    cross join unnest(array['INSERT', 'UPDATE', 'REFERENCES']) p
    where a.attrelid = 'public.user_tickets'::regclass and a.attnum > 0 and not a.attisdropped
      and has_column_privilege(r, 'public.user_tickets', a.attname, p)),
  0,
  'anon / authenticated に、列単位の INSERT・UPDATE・REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    where c.oid = 'public.user_tickets'::regclass and a.grantee = 0),
  0,
  'PUBLIC に、user_tickets の権限が無い'
);

select ok(
  has_table_privilege('authenticated', 'public.user_tickets', 'SELECT'),
  'authenticated に SELECT の権限がある（アプリの RPC が読む）'
);

select is(
  (select count(*)::int
     from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', 'public.user_tickets', p)),
  4,
  'service_role の SELECT・INSERT・UPDATE・DELETE の権限が残っている'
);

select ok(
  has_sequence_privilege('service_role', 'public.user_tickets_id_seq', 'USAGE'),
  'service_role に user_tickets_id_seq の USAGE の権限が残っている'
);

select ok(
  (select c.relrowsecurity from pg_class c where c.oid = 'public.user_tickets'::regclass),
  'user_tickets の RLS が有効'
);

select ok(
  not exists (select 1 from pg_policies
               where schemaname = 'public' and tablename = 'user_tickets'
                 and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')),
  'user_tickets に書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが無い'
);

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'user_tickets' and cmd = 'SELECT'),
  1,
  'user_tickets の SELECT のポリシーは、ちょうど 1 つ'
);

select ok(
  (select roles = array['authenticated']::name[] from pg_policies
    where schemaname = 'public' and tablename = 'user_tickets'
      and policyname = 'select_own_etickets' and cmd = 'SELECT'),
  'select_own_etickets の roles は {authenticated}'
);

-- ---------------------------------------------------------------------------
-- 2. authenticated の A は、直接の書き込みを権限で拒否される（7）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001282a1","role":"authenticated"}', true);

select throws_ok(
  $$ insert into public.user_tickets (id, user_id, ticket_type, definition_id, expired_at)
     values (900001, '00000000-0000-0000-0000-0000001282a1', 'STAR_REWARD', 1, now() + interval '30 days') $$,
  '42501', 'permission denied for table user_tickets',
  'authenticated が id を指定して INSERT すると、権限で拒否される'
);

select throws_ok(
  $$ insert into public.user_tickets (user_id, ticket_type, definition_id, expired_at)
     values ('00000000-0000-0000-0000-0000001282a1', 'STAR_REWARD', 1, now() + interval '30 days') $$,
  '42501', 'permission denied for table user_tickets',
  'authenticated が id を指定せずに INSERT しても、権限で拒否される'
);

select throws_ok(
  $$ update public.user_tickets set is_used = true
      where user_id = '00000000-0000-0000-0000-0000001282a1' $$,
  '42501', 'permission denied for table user_tickets',
  'authenticated は、自分の行の is_used を UPDATE できない'
);

select throws_ok(
  $$ update public.user_tickets set expired_at = now() + interval '3650 days'
      where user_id = '00000000-0000-0000-0000-0000001282a1' $$,
  '42501', 'permission denied for table user_tickets',
  'authenticated は、自分の行の expired_at を UPDATE できない'
);

select throws_ok(
  $$ update public.user_tickets set definition_id = 1
      where user_id = '00000000-0000-0000-0000-0000001282a1' $$,
  '42501', 'permission denied for table user_tickets',
  'authenticated は、自分の行の definition_id を UPDATE できない'
);

select throws_ok(
  $$ delete from public.user_tickets
      where user_id = '00000000-0000-0000-0000-0000001282a1' $$,
  '42501', 'permission denied for table user_tickets',
  'authenticated は、自分の行を DELETE できない'
);

select throws_ok(
  $$ truncate public.user_tickets $$,
  '42501', 'permission denied for table user_tickets',
  'authenticated は TRUNCATE できない'
);

-- ---------------------------------------------------------------------------
-- 3. authenticated の A は、自分の行だけ読める。RPC も自分の分だけ（4）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int from public.user_tickets
    where user_id = '00000000-0000-0000-0000-0000001282a1'),
  1,
  'authenticated の A は、自分の行を 1 件 SELECT できる'
);

select is(
  (select count(*)::int from public.user_tickets
    where user_id = '00000000-0000-0000-0000-0000001282b1'),
  0,
  'authenticated の A は、B の行を SELECT できない'
);

select is(
  (select count(*)::int from public.get_user_available_tickets('00000000-0000-0000-0000-0000001282a1')),
  1,
  'get_user_available_tickets(A) を A が呼ぶと、1 行返る'
);

select is(
  (select count(*)::int from public.get_user_available_tickets('00000000-0000-0000-0000-0000001282b1')),
  0,
  'get_user_available_tickets(B) を A が呼んでも、0 行（RLS で他人の行は見えない）'
);

-- ---------------------------------------------------------------------------
-- 4. anon は、直接の書き込みを拒否され、何も読めない（3）
-- ---------------------------------------------------------------------------
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ insert into public.user_tickets (id, user_id, ticket_type, definition_id, expired_at)
     values (900002, '00000000-0000-0000-0000-0000001282a1', 'STAR_REWARD', 1, now() + interval '30 days') $$,
  '42501', 'permission denied for table user_tickets',
  'anon が id を指定して INSERT すると、権限で拒否される'
);

select throws_ok(
  $$ update public.user_tickets set is_used = true $$,
  '42501', 'permission denied for table user_tickets',
  'anon は UPDATE できない'
);

select is(
  (select count(*)::int from public.user_tickets),
  0,
  'anon は、user_tickets の行を 1 件も SELECT できない'
);

-- ---------------------------------------------------------------------------
-- 5. service_role は、書き込める（管理用の経路は壊れていない）（4）
-- ---------------------------------------------------------------------------
reset role;
set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);

select lives_ok(
  $$ insert into public.user_tickets (user_id, ticket_type, definition_id, expired_at)
     values ('00000000-0000-0000-0000-0000001282a1', 'SPECIAL_OFFER', 1, now() + interval '30 days') $$,
  'service_role は、id を指定せずに INSERT できる（シーケンスの権限が残っている）'
);

select lives_ok(
  $$ update public.user_tickets set is_used = true
      where user_id = '00000000-0000-0000-0000-0000001282a1' and ticket_type = 'STAR_REWARD' $$,
  'service_role は、is_used = true に UPDATE できる'
);

select ok(
  (select used_at is not null from public.user_tickets
    where user_id = '00000000-0000-0000-0000-0000001282a1' and ticket_type = 'STAR_REWARD'),
  'UPDATE で、トリガー trigger_set_used_at が used_at を設定している'
);

select lives_ok(
  $$ delete from public.user_tickets
      where user_id = '00000000-0000-0000-0000-0000001282a1' and ticket_type = 'SPECIAL_OFFER' $$,
  'service_role は DELETE できる'
);

select * from finish();

rollback;
