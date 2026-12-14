-- Issue #1280: 読み取り専用のマスタ 4 表（prefectures・e_tickets_promotions・e_tickets_special_offers・staff_schedules）の
-- 直接の書き込みが閉じていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261116100000_revoke_write_privileges_on_readonly_master_tables.sql 適用後の状態そのままで通る
-- （一時の GRANT・ポリシーは足さない）。
--
-- 確認すること:
--   - anon / authenticated に、書き込み系の権限が、テーブル単位・列単位とも無い。PUBLIC に権限が無い
--   - anon が読めるのは prefectures・e_tickets_promotions・e_tickets_special_offers の 3 表（公開マスタ）。
--     staff_schedules は anon に権限が無く、authenticated だけが読める（#554 の状態を保つ）
--   - service_role の権限（SELECT・INSERT・UPDATE・DELETE とシーケンスの USAGE）は残る。RLS は有効
--   - INSERT・UPDATE・DELETE・ALL のポリシーが無い
--   - REST 相当（set local role）の直接の INSERT・UPDATE・DELETE・TRUNCATE は、権限で 42501（4 表 × anon / authenticated）
--     （INSERT / UPDATE は、権限の検査が NOT NULL などの検査より先に行われるので、列の値を指定しなくても 42501 になる）
--   - 所有者と service_role は prefectures に INSERT・UPDATE・DELETE できる（管理用の経路は壊れていない）
--
-- 対象外: 4 表の SELECT のポリシーの名前・roles（変えていない。マイグレーションの DO ブロックも見ない）。
begin;

create extension if not exists pgtap with schema extensions;

select plan(53);

-- テストデータ（rollback で消える。所有者の権限で入れる。seed と同じ経路）
insert into public.prefectures (name) values ('テスト県 1280');

insert into public.e_tickets_promotions (short_name, name, discount_type, discount_value)
values ('テスト 1280', 'テストプロモーション 1280', 'percent', 10);

insert into public.e_tickets_special_offers (short_name, name, special_price, target_sku_id)
values ('テスト 1280', 'テスト特別オファー 1280', 1, 'sku-1280');

-- ---------------------------------------------------------------------------
-- 1. 権限・RLS・ポリシーの定義（9）
-- ---------------------------------------------------------------------------
create temporary table t1280_tables (name text primary key) on commit drop;
insert into t1280_tables values ('prefectures'), ('e_tickets_promotions'), ('e_tickets_special_offers'), ('staff_schedules');

select is(
  (select count(*)::int
     from t1280_tables t
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege(r, format('public.%I', t.name), p)),
  0,
  '4 表とも、anon / authenticated に、テーブル単位の書き込み系の権限（6 種類）が無い'
);

select is(
  (select count(*)::int
     from t1280_tables t
    cross join unnest(array['anon', 'authenticated']) r
    cross join pg_attribute a
    cross join unnest(array['INSERT', 'UPDATE', 'REFERENCES']) p
    where a.attrelid = format('public.%I', t.name)::regclass and a.attnum > 0 and not a.attisdropped
      and has_column_privilege(r, format('public.%I', t.name), a.attname, p)),
  0,
  '4 表とも、anon / authenticated に、列単位の INSERT・UPDATE・REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from t1280_tables t, pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    where c.oid = format('public.%I', t.name)::regclass and a.grantee = 0),
  0,
  '4 表とも、PUBLIC に権限が無い'
);

select is(
  (select count(*)::int from t1280_tables t where has_table_privilege('anon', format('public.%I', t.name), 'SELECT')),
  3,
  'anon が SELECT できるのは 3 表（prefectures・e_tickets_promotions・e_tickets_special_offers）で、staff_schedules は含まない'
);

select ok(
  not has_table_privilege('anon', 'public.staff_schedules', 'SELECT')
    and not has_any_column_privilege('anon', 'public.staff_schedules', 'SELECT'),
  'staff_schedules に、anon の SELECT の権限が、テーブル単位・列単位とも無い（#554 の状態を保つ）'
);

select is(
  (select count(*)::int from t1280_tables t where has_table_privilege('authenticated', format('public.%I', t.name), 'SELECT')),
  4,
  'authenticated は、4 表とも SELECT できる'
);

select is(
  (select count(*)::int
     from t1280_tables t
    cross join unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', format('public.%I', t.name), p)),
  16,
  'service_role の SELECT・INSERT・UPDATE・DELETE の権限が、4 表とも残っている'
);

select is(
  (select count(*)::int from t1280_tables t
    where (select c.relrowsecurity from pg_class c where c.oid = format('public.%I', t.name)::regclass)),
  4,
  '4 表とも RLS が有効'
);

select is(
  (select count(*)::int from pg_policies p
    where p.schemaname = 'public' and p.tablename in (select name from t1280_tables)
      and p.cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')),
  0,
  '4 表に、書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが無い'
);

-- ---------------------------------------------------------------------------
-- 2. authenticated は、直接の書き込みを権限で拒否され、読み取りはできる（20）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000001280","role":"authenticated"}', true);

select throws_ok(
  $$ insert into public.prefectures default values $$,
  '42501', 'permission denied for table prefectures',
  'authenticated は、prefectures に INSERT できない'
);

select throws_ok(
  $$ update public.prefectures set id = id $$,
  '42501', 'permission denied for table prefectures',
  'authenticated は、prefectures を UPDATE できない'
);

select throws_ok(
  $$ delete from public.prefectures $$,
  '42501', 'permission denied for table prefectures',
  'authenticated は、prefectures を DELETE できない'
);

select throws_ok(
  $$ truncate public.prefectures $$,
  '42501', 'permission denied for table prefectures',
  'authenticated は、prefectures を TRUNCATE できない'
);

select throws_ok(
  $$ insert into public.e_tickets_promotions default values $$,
  '42501', 'permission denied for table e_tickets_promotions',
  'authenticated は、e_tickets_promotions に INSERT できない'
);

select throws_ok(
  $$ update public.e_tickets_promotions set id = id $$,
  '42501', 'permission denied for table e_tickets_promotions',
  'authenticated は、e_tickets_promotions を UPDATE できない'
);

select throws_ok(
  $$ delete from public.e_tickets_promotions $$,
  '42501', 'permission denied for table e_tickets_promotions',
  'authenticated は、e_tickets_promotions を DELETE できない'
);

select throws_ok(
  $$ truncate public.e_tickets_promotions $$,
  '42501', 'permission denied for table e_tickets_promotions',
  'authenticated は、e_tickets_promotions を TRUNCATE できない'
);

select throws_ok(
  $$ insert into public.e_tickets_special_offers default values $$,
  '42501', 'permission denied for table e_tickets_special_offers',
  'authenticated は、e_tickets_special_offers に INSERT できない'
);

select throws_ok(
  $$ update public.e_tickets_special_offers set id = id $$,
  '42501', 'permission denied for table e_tickets_special_offers',
  'authenticated は、e_tickets_special_offers を UPDATE できない'
);

select throws_ok(
  $$ delete from public.e_tickets_special_offers $$,
  '42501', 'permission denied for table e_tickets_special_offers',
  'authenticated は、e_tickets_special_offers を DELETE できない'
);

select throws_ok(
  $$ truncate public.e_tickets_special_offers $$,
  '42501', 'permission denied for table e_tickets_special_offers',
  'authenticated は、e_tickets_special_offers を TRUNCATE できない'
);

select throws_ok(
  $$ insert into public.staff_schedules default values $$,
  '42501', 'permission denied for table staff_schedules',
  'authenticated は、staff_schedules に INSERT できない'
);

select throws_ok(
  $$ update public.staff_schedules set id = id $$,
  '42501', 'permission denied for table staff_schedules',
  'authenticated は、staff_schedules を UPDATE できない'
);

select throws_ok(
  $$ delete from public.staff_schedules $$,
  '42501', 'permission denied for table staff_schedules',
  'authenticated は、staff_schedules を DELETE できない'
);

select throws_ok(
  $$ truncate public.staff_schedules $$,
  '42501', 'permission denied for table staff_schedules',
  'authenticated は、staff_schedules を TRUNCATE できない'
);

select is((select count(*)::int from public.prefectures where name = 'テスト県 1280'), 1,
  'authenticated は、prefectures を SELECT できる');

select is((select count(*)::int from public.e_tickets_promotions where short_name = 'テスト 1280'), 1,
  'authenticated は、e_tickets_promotions を SELECT できる');

select is((select count(*)::int from public.e_tickets_special_offers where short_name = 'テスト 1280'), 1,
  'authenticated は、e_tickets_special_offers を SELECT できる');

select lives_ok(
  $$ select count(*) from public.staff_schedules $$,
  'authenticated は、staff_schedules を SELECT できる'
);

-- ---------------------------------------------------------------------------
-- 3. anon は、直接の書き込みを権限で拒否される。3 表は読めるが、staff_schedules は読めない
-- ---------------------------------------------------------------------------
reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ insert into public.prefectures default values $$,
  '42501', 'permission denied for table prefectures',
  'anon は、prefectures に INSERT できない'
);

select throws_ok(
  $$ update public.prefectures set id = id $$,
  '42501', 'permission denied for table prefectures',
  'anon は、prefectures を UPDATE できない'
);

select throws_ok(
  $$ delete from public.prefectures $$,
  '42501', 'permission denied for table prefectures',
  'anon は、prefectures を DELETE できない'
);

select throws_ok(
  $$ truncate public.prefectures $$,
  '42501', 'permission denied for table prefectures',
  'anon は、prefectures を TRUNCATE できない'
);

select throws_ok(
  $$ insert into public.e_tickets_promotions default values $$,
  '42501', 'permission denied for table e_tickets_promotions',
  'anon は、e_tickets_promotions に INSERT できない'
);

select throws_ok(
  $$ update public.e_tickets_promotions set id = id $$,
  '42501', 'permission denied for table e_tickets_promotions',
  'anon は、e_tickets_promotions を UPDATE できない'
);

select throws_ok(
  $$ delete from public.e_tickets_promotions $$,
  '42501', 'permission denied for table e_tickets_promotions',
  'anon は、e_tickets_promotions を DELETE できない'
);

select throws_ok(
  $$ truncate public.e_tickets_promotions $$,
  '42501', 'permission denied for table e_tickets_promotions',
  'anon は、e_tickets_promotions を TRUNCATE できない'
);

select throws_ok(
  $$ insert into public.e_tickets_special_offers default values $$,
  '42501', 'permission denied for table e_tickets_special_offers',
  'anon は、e_tickets_special_offers に INSERT できない'
);

select throws_ok(
  $$ update public.e_tickets_special_offers set id = id $$,
  '42501', 'permission denied for table e_tickets_special_offers',
  'anon は、e_tickets_special_offers を UPDATE できない'
);

select throws_ok(
  $$ delete from public.e_tickets_special_offers $$,
  '42501', 'permission denied for table e_tickets_special_offers',
  'anon は、e_tickets_special_offers を DELETE できない'
);

select throws_ok(
  $$ truncate public.e_tickets_special_offers $$,
  '42501', 'permission denied for table e_tickets_special_offers',
  'anon は、e_tickets_special_offers を TRUNCATE できない'
);

select throws_ok(
  $$ insert into public.staff_schedules default values $$,
  '42501', 'permission denied for table staff_schedules',
  'anon は、staff_schedules に INSERT できない'
);

select throws_ok(
  $$ update public.staff_schedules set id = id $$,
  '42501', 'permission denied for table staff_schedules',
  'anon は、staff_schedules を UPDATE できない'
);

select throws_ok(
  $$ delete from public.staff_schedules $$,
  '42501', 'permission denied for table staff_schedules',
  'anon は、staff_schedules を DELETE できない'
);

select throws_ok(
  $$ truncate public.staff_schedules $$,
  '42501', 'permission denied for table staff_schedules',
  'anon は、staff_schedules を TRUNCATE できない'
);

select is((select count(*)::int from public.prefectures where name = 'テスト県 1280'), 1,
  'anon は、prefectures を SELECT できる（ポリシーが TO public の公開マスタ）');

select is((select count(*)::int from public.e_tickets_promotions where short_name = 'テスト 1280'), 1,
  'anon は、e_tickets_promotions を SELECT できる');

select is((select count(*)::int from public.e_tickets_special_offers where short_name = 'テスト 1280'), 1,
  'anon は、e_tickets_special_offers を SELECT できる');

select throws_ok(
  $$ select count(*) from public.staff_schedules $$,
  '42501', 'permission denied for table staff_schedules',
  'anon は、staff_schedules を SELECT できない（権限が無い）'
);

-- ---------------------------------------------------------------------------
-- 4. 所有者と service_role は、書き込める（管理用の経路は壊れていない）
-- ---------------------------------------------------------------------------
reset role;

select lives_ok(
  $$ insert into public.prefectures (name) values ('テスト県 1280 own') $$,
  '所有者は、prefectures に INSERT できる（seed と同じ）'
);

set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);

select lives_ok(
  $$ insert into public.prefectures (name) values ('テスト県 1280 svc') $$,
  'service_role は、id を指定せずに prefectures に INSERT できる（シーケンスの権限が残っている）'
);

select lives_ok(
  $$ update public.prefectures set name = 'テスト県 1280 svc2' where name = 'テスト県 1280 svc' $$,
  'service_role は、prefectures を UPDATE できる'
);

select lives_ok(
  $$ delete from public.prefectures where name = 'テスト県 1280 svc2' $$,
  'service_role は、prefectures を DELETE できる'
);

reset role;

select * from finish();

rollback;
