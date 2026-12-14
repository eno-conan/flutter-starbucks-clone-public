-- Issue #1281・#1293: campaign_settings の直接の書き込みと、anon の読み取りが閉じていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261204100000_revoke_anon_select_on_campaign_settings.sql まで適用した状態そのままで通る
-- （一時の GRANT・ポリシーは足さない）。
--
-- 確認すること:
--   - anon / authenticated に、書き込み系の権限が、テーブル単位・列単位とも無い。PUBLIC に権限が無い
--   - authenticated の SELECT の権限はある。anon の SELECT の権限は、テーブル単位・列単位とも無い
--   - service_role の権限（SELECT・INSERT・UPDATE・DELETE とシーケンスの USAGE）は残る。RLS は有効
--   - INSERT・UPDATE・DELETE・ALL のポリシーが無く、SELECT のポリシーはちょうど 1 つ（roles は {authenticated}）
--   - REST 相当（set local role）の直接の INSERT（id の指定あり・なし）・UPDATE・DELETE・TRUNCATE は、権限で 42501
--   - authenticated はアプリと同じクエリで有効なキャンペーンを読める。anon は、権限で 42501
--   - service_role は INSERT・UPDATE（トリガーで updated_at が更新される）・DELETE できる
begin;

create extension if not exists pgtap with schema extensions;

select plan(28);

-- テストデータ（rollback で消える）。所有者（postgres）で INSERT できることの確認を兼ねる
select lives_ok(
  $$ insert into public.campaign_settings (campaign_name, start_date, end_date, is_active, updated_at)
     values ('test_campaign_1281', now() - interval '1 day', now() + interval '30 days', true, '2020-01-01') $$,
  '所有者は、campaign_settings に INSERT できる（seed と同じ）'
);

-- ---------------------------------------------------------------------------
-- 1. 権限とポリシーの定義（11）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege(r, 'public.campaign_settings', p)),
  0,
  'anon / authenticated に、テーブル単位の書き込み系の権限（6 種類）が無い'
);

select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join pg_attribute a
    cross join unnest(array['INSERT', 'UPDATE', 'REFERENCES']) p
    where a.attrelid = 'public.campaign_settings'::regclass and a.attnum > 0 and not a.attisdropped
      and has_column_privilege(r, 'public.campaign_settings', a.attname, p)),
  0,
  'anon / authenticated に、列単位の INSERT・UPDATE・REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    where c.oid = 'public.campaign_settings'::regclass and a.grantee = 0),
  0,
  'PUBLIC に、campaign_settings の権限が無い'
);

select ok(
  has_table_privilege('authenticated', 'public.campaign_settings', 'SELECT'),
  'authenticated に SELECT の権限がある（アプリが読む）'
);

select ok(
  not has_any_column_privilege('anon', 'public.campaign_settings', 'SELECT'),
  'anon に SELECT の権限が無い（テーブル単位・列単位とも）'
);

select is(
  (select count(*)::int
     from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', 'public.campaign_settings', p)),
  4,
  'service_role の SELECT・INSERT・UPDATE・DELETE の権限が残っている'
);

select ok(
  has_sequence_privilege('service_role', 'public.campaign_settings_id_seq', 'USAGE'),
  'service_role に campaign_settings_id_seq の USAGE の権限が残っている'
);

select ok(
  (select c.relrowsecurity from pg_class c where c.oid = 'public.campaign_settings'::regclass),
  'campaign_settings の RLS が有効'
);

select ok(
  not exists (select 1 from pg_policies
               where schemaname = 'public' and tablename = 'campaign_settings'
                 and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')),
  'campaign_settings に書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが無い'
);

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'campaign_settings' and cmd = 'SELECT'),
  1,
  'campaign_settings の SELECT のポリシーは、ちょうど 1 つ'
);

select ok(
  (select roles = array['authenticated']::name[] from pg_policies
    where schemaname = 'public' and tablename = 'campaign_settings'
      and policyname = 'authenticated_users_can_read_campaigns' and cmd = 'SELECT'),
  'authenticated_users_can_read_campaigns の roles は {authenticated}'
);

-- ---------------------------------------------------------------------------
-- 2. authenticated は、直接の書き込みを権限で拒否され、読み取りはできる（7）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001281a1","role":"authenticated"}', true);

select throws_ok(
  $$ insert into public.campaign_settings (id, campaign_name, start_date, end_date)
     values (900001, 'test_campaign_1281_x', now(), now() + interval '30 days') $$,
  '42501', 'permission denied for table campaign_settings',
  'authenticated が id を指定して INSERT すると、権限で拒否される'
);

select throws_ok(
  $$ insert into public.campaign_settings (campaign_name, start_date, end_date)
     values ('test_campaign_1281_y', now(), now() + interval '30 days') $$,
  '42501', 'permission denied for table campaign_settings',
  'authenticated が id を指定せずに INSERT しても、権限で拒否される'
);

select throws_ok(
  $$ update public.campaign_settings set is_active = false
      where campaign_name = 'test_campaign_1281' $$,
  '42501', 'permission denied for table campaign_settings',
  'authenticated は、is_active を UPDATE できない'
);

select throws_ok(
  $$ update public.campaign_settings set end_date = now() + interval '3650 days'
      where campaign_name = 'test_campaign_1281' $$,
  '42501', 'permission denied for table campaign_settings',
  'authenticated は、end_date を UPDATE できない'
);

select throws_ok(
  $$ delete from public.campaign_settings
      where campaign_name = 'test_campaign_1281' $$,
  '42501', 'permission denied for table campaign_settings',
  'authenticated は DELETE できない'
);

select throws_ok(
  $$ truncate public.campaign_settings $$,
  '42501', 'permission denied for table campaign_settings',
  'authenticated は TRUNCATE できない'
);

select is(
  (select count(*)::int from (
     select start_date, end_date, is_active from public.campaign_settings
      where campaign_name = 'test_campaign_1281' and is_active = true) q),
  1,
  'authenticated は、アプリと同じクエリで有効なキャンペーンを 1 行 SELECT できる'
);

-- ---------------------------------------------------------------------------
-- 3. anon は、直接の書き込みも読み取りも、権限で拒否される（5）
-- ---------------------------------------------------------------------------
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ insert into public.campaign_settings (campaign_name, start_date, end_date)
     values ('test_campaign_1281_z', now(), now() + interval '30 days') $$,
  '42501', 'permission denied for table campaign_settings',
  'anon は INSERT できない'
);

select throws_ok(
  $$ update public.campaign_settings set is_active = false $$,
  '42501', 'permission denied for table campaign_settings',
  'anon は UPDATE できない'
);

select throws_ok(
  $$ delete from public.campaign_settings $$,
  '42501', 'permission denied for table campaign_settings',
  'anon は DELETE できない'
);

select throws_ok(
  $$ truncate public.campaign_settings $$,
  '42501', 'permission denied for table campaign_settings',
  'anon は TRUNCATE できない'
);

select throws_ok(
  $$ select start_date, end_date, is_active from public.campaign_settings
      where campaign_name = 'test_campaign_1281' and is_active = true $$,
  '42501', 'permission denied for table campaign_settings',
  'anon は、アプリと同じクエリが権限で拒否される'
);

-- ---------------------------------------------------------------------------
-- 4. service_role は、書き込める（管理用の経路は壊れていない）（4）
-- ---------------------------------------------------------------------------
reset role;
set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);

select lives_ok(
  $$ insert into public.campaign_settings (campaign_name, start_date, end_date)
     values ('test_campaign_1281_svc', now(), now() + interval '30 days') $$,
  'service_role は、id を指定せずに INSERT できる（シーケンスの権限が残っている）'
);

select lives_ok(
  $$ update public.campaign_settings set is_active = false
      where campaign_name = 'test_campaign_1281' $$,
  'service_role は UPDATE できる'
);

select ok(
  (select updated_at > '2020-01-01'::timestamptz from public.campaign_settings
    where campaign_name = 'test_campaign_1281'),
  'UPDATE で、トリガー update_campaign_settings_updated_at が updated_at を更新している'
);

select lives_ok(
  $$ delete from public.campaign_settings where campaign_name = 'test_campaign_1281_svc' $$,
  'service_role は DELETE できる'
);

select * from finish();

rollback;
