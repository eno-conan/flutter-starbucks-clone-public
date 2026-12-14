-- Issue #1277（PR A: マスタ系 4 個）: マスタ系のシーケンスに、anon / authenticated の権限が無いことのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261109100000_revoke_sequence_privileges_on_master_tables.sql 適用後の状態そのままで通る
-- （一時の GRANT は足さない）。
--
-- 確認すること:
--   - prefectures・campaign_settings・e_tickets_promotions・e_tickets_special_offers の各 id_seq に、
--     anon / authenticated の USAGE・SELECT・UPDATE の権限が無い
--   - nextval / setval / 値の直接の読み取りは、anon / authenticated のどちらでも、権限で 42501 になる
--   - prefectures・e_tickets_promotions の SELECT は、anon / authenticated ともにできる（アプリが読む）
--   - 所有者と service_role は、prefectures に INSERT できる（シーケンスの既定値 nextval が通る）
begin;

create extension if not exists pgtap with schema extensions;

select plan(14);

-- 対象の 4 つのシーケンス
create temporary table t1277a_sequences (name text primary key) on commit drop;
insert into t1277a_sequences values
  ('prefectures_id_seq'), ('campaign_settings_id_seq'),
  ('e_tickets_promotions_id_seq'), ('e_tickets_special_offers_id_seq');

-- ---------------------------------------------------------------------------
-- 1. 権限の定義（4 シーケンス × 2 ロール × 3 種類。違反が 0 件）（2）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int
     from t1277a_sequences s
    cross join unnest(array['anon', 'authenticated']) r
    cross join unnest(array['USAGE', 'SELECT', 'UPDATE']) p
    where has_sequence_privilege(r, format('public.%I', s.name), p)),
  0,
  '4 つのシーケンスとも、anon / authenticated に USAGE・SELECT・UPDATE の権限が無い'
);

select is(
  (select count(*)::int from t1277a_sequences s
    where to_regclass(format('public.%I', s.name)) is not null),
  4,
  '対象の 4 つのシーケンスが存在する（名前の変更で、上の検査が空振りしない）'
);

-- ---------------------------------------------------------------------------
-- 2. 実際に呼ぶと、権限で拒否される（anon 3 + authenticated 3 = 6）
-- ---------------------------------------------------------------------------
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ select nextval('public.prefectures_id_seq') $$,
  '42501', 'permission denied for sequence prefectures_id_seq',
  'anon の nextval は権限で拒否される'
);

select throws_ok(
  $$ select setval('public.campaign_settings_id_seq', 1) $$,
  '42501', 'permission denied for sequence campaign_settings_id_seq',
  'anon の setval は権限で拒否される'
);

select throws_ok(
  $$ select last_value from public.e_tickets_promotions_id_seq $$,
  '42501', 'permission denied for sequence e_tickets_promotions_id_seq',
  'anon は、シーケンスの値を直接読めない'
);

reset role;
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014b1","role":"authenticated"}', true);

select throws_ok(
  $$ select nextval('public.e_tickets_special_offers_id_seq') $$,
  '42501', 'permission denied for sequence e_tickets_special_offers_id_seq',
  'authenticated の nextval は権限で拒否される'
);

select throws_ok(
  $$ select setval('public.prefectures_id_seq', 1) $$,
  '42501', 'permission denied for sequence prefectures_id_seq',
  'authenticated の setval は権限で拒否される'
);

select throws_ok(
  $$ select last_value from public.campaign_settings_id_seq $$,
  '42501', 'permission denied for sequence campaign_settings_id_seq',
  'authenticated は、シーケンスの値を直接読めない'
);

-- ---------------------------------------------------------------------------
-- 3. 読み取りは、これまでどおりできる（アプリが読む）（2）
-- ---------------------------------------------------------------------------
select lives_ok(
  $$ select count(*) from public.prefectures $$,
  'authenticated は prefectures を SELECT できる'
);

reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select lives_ok(
  $$ select count(*) from public.e_tickets_promotions $$,
  'anon は e_tickets_promotions を SELECT できる'
);

-- ---------------------------------------------------------------------------
-- 4. 管理用の経路は壊れていない（所有者と service_role の INSERT で、シーケンスの既定値が通る）（4）
-- ---------------------------------------------------------------------------
reset role;
select set_config('request.jwt.claims', '', true);

select lives_ok(
  $$ insert into public.prefectures (name) values ('テスト県 1277A（所有者）') $$,
  '所有者は、シーケンスの既定値（nextval）を使って prefectures に INSERT できる'
);

set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);

select lives_ok(
  $$ insert into public.prefectures (name) values ('テスト県 1277A') $$,
  'service_role は prefectures に INSERT できる（シーケンスの権限が残っている）'
);

reset role;
select ok(
  has_sequence_privilege('service_role', 'public.prefectures_id_seq', 'USAGE'),
  'service_role の USAGE 権限は残っている'
);

select is(
  (select count(*)::int from public.prefectures where name like 'テスト県 1277A%'),
  2,
  '所有者と service_role の INSERT が、どちらも反映されている'
);

select * from finish();

rollback;
