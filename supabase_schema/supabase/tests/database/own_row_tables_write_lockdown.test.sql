-- Issue #1296: 「本人の行」の 7 表の、使われていない権限が取り消されていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261115100000（INSERT ポリシー）と 20261115110000_revoke_excess_privileges_on_own_row_tables.sql
-- （権限の取り消し）が適用済みの状態そのままで通る（一時の GRANT・ポリシーは足さない）。
--
-- 対象: carts・carts_detail・user_fcm_tokens・user_mail_settings・user_nickname・user_profile_details・poc_realtime
--
-- 確認すること:
--   - anon に、書き込み系の 6 権限（INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES）が、テーブル単位・列単位とも無い
--   - authenticated に、TRUNCATE・TRIGGER・REFERENCES が無い。INSERT・UPDATE・DELETE は、表ごとに、アプリが使うものだけ残る
--       carts              : INSERT・UPDATE・DELETE      carts_detail       : INSERT・DELETE
--       user_fcm_tokens    : INSERT・UPDATE・DELETE      user_mail_settings : なし
--       user_nickname      : INSERT・UPDATE・DELETE      user_profile_details: なし
--       poc_realtime       : INSERT
--   - anon・authenticated の SELECT、service_role の SELECT・INSERT・UPDATE・DELETE は残る。PUBLIC に権限が無い。RLS は有効
--   - 利用者 A（authenticated）が、本人の行で、アプリが使う操作（upsert・INSERT・UPDATE・DELETE）を実行できる
--   - 外した操作（carts_detail の UPDATE、mail・profile の INSERT・UPDATE・DELETE、poc_realtime の UPDATE・DELETE、
--     TRUNCATE）は、権限で 42501 になる。mail・profile の本人の行の DELETE は、`*_deny_delete` が permissive で
--     効いていなかったが、権限を外したことで塞がり、行が残る
--   - service_role は user_mail_settings・user_profile_details に INSERT できる（Edge Function completeSignup と同じ経路）
--
-- ポリシーは変えないので、ポリシーの検査はここに入れない（rls_insert_carts_detail_poc_realtime.test.sql などが担当）。
begin;

create extension if not exists pgtap with schema extensions;

select plan(68);

-- テスト用の利用者 A と、そのカート・外部キー先（rollback で消える）
insert into auth.users (id, email)
values ('00000000-0000-0000-0000-0000001296a1', 'own-row-a-1296@example.test');

insert into public.sizes (size_name) values ('テストサイズ 1296 own');
insert into public.temperature_types (type_name) values ('テスト温度 1296 own');
insert into public.products (product_name) values ('テスト商品 1296 own');

-- ---------------------------------------------------------------------------
-- 1. 権限の定義（テーブル単位）
-- ---------------------------------------------------------------------------
-- anon: 書き込み系の 6 権限（テーブル単位）が無い（7）
select is(
  (select count(*)::int
     from unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('anon', 'public.carts', p)),
  0,
  'carts: anon に、テーブル単位の書き込み系の権限（6 種類）が無い'
);

select is(
  (select count(*)::int
     from unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('anon', 'public.carts_detail', p)),
  0,
  'carts_detail: anon に、テーブル単位の書き込み系の権限（6 種類）が無い'
);

select is(
  (select count(*)::int
     from unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('anon', 'public.user_fcm_tokens', p)),
  0,
  'user_fcm_tokens: anon に、テーブル単位の書き込み系の権限（6 種類）が無い'
);

select is(
  (select count(*)::int
     from unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('anon', 'public.user_mail_settings', p)),
  0,
  'user_mail_settings: anon に、テーブル単位の書き込み系の権限（6 種類）が無い'
);

select is(
  (select count(*)::int
     from unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('anon', 'public.user_nickname', p)),
  0,
  'user_nickname: anon に、テーブル単位の書き込み系の権限（6 種類）が無い'
);

select is(
  (select count(*)::int
     from unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('anon', 'public.user_profile_details', p)),
  0,
  'user_profile_details: anon に、テーブル単位の書き込み系の権限（6 種類）が無い'
);

select is(
  (select count(*)::int
     from unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('anon', 'public.poc_realtime', p)),
  0,
  'poc_realtime: anon に、テーブル単位の書き込み系の権限（6 種類）が無い'
);


-- authenticated: TRUNCATE・TRIGGER・REFERENCES（テーブル単位）が無い（7）
select is(
  (select count(*)::int
     from unnest(array['TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('authenticated', 'public.carts', p)),
  0,
  'carts: authenticated に TRUNCATE・TRIGGER・REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from unnest(array['TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('authenticated', 'public.carts_detail', p)),
  0,
  'carts_detail: authenticated に TRUNCATE・TRIGGER・REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from unnest(array['TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('authenticated', 'public.user_fcm_tokens', p)),
  0,
  'user_fcm_tokens: authenticated に TRUNCATE・TRIGGER・REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from unnest(array['TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('authenticated', 'public.user_mail_settings', p)),
  0,
  'user_mail_settings: authenticated に TRUNCATE・TRIGGER・REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from unnest(array['TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('authenticated', 'public.user_nickname', p)),
  0,
  'user_nickname: authenticated に TRUNCATE・TRIGGER・REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from unnest(array['TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('authenticated', 'public.user_profile_details', p)),
  0,
  'user_profile_details: authenticated に TRUNCATE・TRIGGER・REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from unnest(array['TRUNCATE', 'TRIGGER', 'REFERENCES']) p
    where has_table_privilege('authenticated', 'public.poc_realtime', p)),
  0,
  'poc_realtime: authenticated に TRUNCATE・TRIGGER・REFERENCES の権限が無い'
);


-- authenticated: INSERT・UPDATE・DELETE が、残す権限と完全に一致する（7）
select is(
  (select coalesce(string_agg(p, ',' order by p), '')
     from unnest(array['INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('authenticated', 'public.carts', p)),
  'DELETE,INSERT,UPDATE',
  'carts: authenticated の INSERT・UPDATE・DELETE が、残す権限（DELETE・INSERT・UPDATE）と一致する'
);

select is(
  (select coalesce(string_agg(p, ',' order by p), '')
     from unnest(array['INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('authenticated', 'public.carts_detail', p)),
  'DELETE,INSERT',
  'carts_detail: authenticated の INSERT・UPDATE・DELETE が、残す権限（DELETE・INSERT）と一致する'
);

select is(
  (select coalesce(string_agg(p, ',' order by p), '')
     from unnest(array['INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('authenticated', 'public.user_fcm_tokens', p)),
  'DELETE,INSERT,UPDATE',
  'user_fcm_tokens: authenticated の INSERT・UPDATE・DELETE が、残す権限（DELETE・INSERT・UPDATE）と一致する'
);

select is(
  (select coalesce(string_agg(p, ',' order by p), '')
     from unnest(array['INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('authenticated', 'public.user_mail_settings', p)),
  '',
  'user_mail_settings: authenticated の INSERT・UPDATE・DELETE が、残す権限（なし）と一致する'
);

select is(
  (select coalesce(string_agg(p, ',' order by p), '')
     from unnest(array['INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('authenticated', 'public.user_nickname', p)),
  'DELETE,INSERT,UPDATE',
  'user_nickname: authenticated の INSERT・UPDATE・DELETE が、残す権限（DELETE・INSERT・UPDATE）と一致する'
);

select is(
  (select coalesce(string_agg(p, ',' order by p), '')
     from unnest(array['INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('authenticated', 'public.user_profile_details', p)),
  '',
  'user_profile_details: authenticated の INSERT・UPDATE・DELETE が、残す権限（なし）と一致する'
);

select is(
  (select coalesce(string_agg(p, ',' order by p), '')
     from unnest(array['INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('authenticated', 'public.poc_realtime', p)),
  'INSERT',
  'poc_realtime: authenticated の INSERT・UPDATE・DELETE が、残す権限（INSERT）と一致する'
);


-- anon・authenticated の SELECT がある（7）
select is(
  (select count(*)::int from unnest(array['anon', 'authenticated']) r
    where has_table_privilege(r, 'public.carts', 'SELECT')),
  2,
  'carts: anon・authenticated の SELECT の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['anon', 'authenticated']) r
    where has_table_privilege(r, 'public.carts_detail', 'SELECT')),
  2,
  'carts_detail: anon・authenticated の SELECT の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['anon', 'authenticated']) r
    where has_table_privilege(r, 'public.user_fcm_tokens', 'SELECT')),
  2,
  'user_fcm_tokens: anon・authenticated の SELECT の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['anon', 'authenticated']) r
    where has_table_privilege(r, 'public.user_mail_settings', 'SELECT')),
  2,
  'user_mail_settings: anon・authenticated の SELECT の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['anon', 'authenticated']) r
    where has_table_privilege(r, 'public.user_nickname', 'SELECT')),
  2,
  'user_nickname: anon・authenticated の SELECT の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['anon', 'authenticated']) r
    where has_table_privilege(r, 'public.user_profile_details', 'SELECT')),
  2,
  'user_profile_details: anon・authenticated の SELECT の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['anon', 'authenticated']) r
    where has_table_privilege(r, 'public.poc_realtime', 'SELECT')),
  2,
  'poc_realtime: anon・authenticated の SELECT の権限が残っている'
);


-- service_role の SELECT・INSERT・UPDATE・DELETE が残っている（7）
select is(
  (select count(*)::int from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', 'public.carts', p)),
  4,
  'carts: service_role の SELECT・INSERT・UPDATE・DELETE の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', 'public.carts_detail', p)),
  4,
  'carts_detail: service_role の SELECT・INSERT・UPDATE・DELETE の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', 'public.user_fcm_tokens', p)),
  4,
  'user_fcm_tokens: service_role の SELECT・INSERT・UPDATE・DELETE の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', 'public.user_mail_settings', p)),
  4,
  'user_mail_settings: service_role の SELECT・INSERT・UPDATE・DELETE の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', 'public.user_nickname', p)),
  4,
  'user_nickname: service_role の SELECT・INSERT・UPDATE・DELETE の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', 'public.user_profile_details', p)),
  4,
  'user_profile_details: service_role の SELECT・INSERT・UPDATE・DELETE の権限が残っている'
);

select is(
  (select count(*)::int from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    where has_table_privilege('service_role', 'public.poc_realtime', p)),
  4,
  'poc_realtime: service_role の SELECT・INSERT・UPDATE・DELETE の権限が残っている'
);



-- 列単位（has_column_privilege はテーブル単位の権限も含めて判定する）（2）
select is(
  (select count(*)::int
     from unnest(array['anon', 'authenticated']) r
    cross join unnest(array['carts', 'carts_detail', 'user_fcm_tokens', 'user_mail_settings',
                            'user_nickname', 'user_profile_details', 'poc_realtime']) t
    cross join pg_attribute a
    where a.attrelid = ('public.' || t)::regclass and a.attnum > 0 and not a.attisdropped
      and has_column_privilege(r, ('public.' || t)::regclass, a.attname, 'REFERENCES')),
  0,
  '7 表とも、anon・authenticated に、列単位の REFERENCES の権限が無い'
);

select is(
  (select count(*)::int
     from unnest(array['carts', 'carts_detail', 'user_fcm_tokens', 'user_mail_settings',
                       'user_nickname', 'user_profile_details', 'poc_realtime']) t
    cross join pg_attribute a
    cross join unnest(array['INSERT', 'UPDATE']) p
    where a.attrelid = ('public.' || t)::regclass and a.attnum > 0 and not a.attisdropped
      and has_column_privilege('anon', ('public.' || t)::regclass, a.attname, p)),
  0,
  '7 表とも、anon に、列単位の INSERT・UPDATE の権限が無い'
);

-- PUBLIC に権限が無い・RLS は有効（2）
select is(
  (select count(*)::int
     from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
    where c.oid in ('public.carts'::regclass, 'public.carts_detail'::regclass, 'public.user_fcm_tokens'::regclass,
                    'public.user_mail_settings'::regclass, 'public.user_nickname'::regclass,
                    'public.user_profile_details'::regclass, 'public.poc_realtime'::regclass)
      and a.grantee = 0),
  0,
  '7 表とも、PUBLIC に権限が無い'
);

select is(
  (select count(*)::int from pg_class c
    where c.oid in ('public.carts'::regclass, 'public.carts_detail'::regclass, 'public.user_fcm_tokens'::regclass,
                    'public.user_mail_settings'::regclass, 'public.user_nickname'::regclass,
                    'public.user_profile_details'::regclass, 'public.poc_realtime'::regclass)
      and c.relrowsecurity),
  7,
  '7 表とも、RLS が有効'
);

-- ---------------------------------------------------------------------------
-- 2. service_role は user_mail_settings・user_profile_details に INSERT できる
--    （Edge Function completeSignup と同じ経路。利用者 A の行を作る）
-- ---------------------------------------------------------------------------
set local role service_role;

select lives_ok(
  $$ insert into public.user_mail_settings (user_id)
     values ('00000000-0000-0000-0000-0000001296a1') $$,
  'service_role は user_mail_settings に INSERT できる'
);

select lives_ok(
  $$ insert into public.user_profile_details (user_id)
     values ('00000000-0000-0000-0000-0000001296a1') $$,
  'service_role は user_profile_details に INSERT できる'
);

reset role;

-- ---------------------------------------------------------------------------
-- 3. 利用者 A（authenticated）が、本人の行で、アプリが使う操作を実行できる
-- ---------------------------------------------------------------------------
select set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001296a1","role":"authenticated"}',
  true
);
set local role authenticated;

-- carts: upsert（INSERT ... ON CONFLICT DO UPDATE。lib/data/repository/cart.dart:42）。新規の経路と、既存の行を更新する経路
select lives_ok(
  $$ insert into public.carts (user_id, store_number)
     values ('00000000-0000-0000-0000-0000001296a1', (select store_number from public.stores order by store_number limit 1))
     on conflict (user_id) do update set store_number = excluded.store_number $$,
  'carts: 本人の行を upsert できる（新規の INSERT の経路）'
);

select lives_ok(
  $$ insert into public.carts (user_id, store_number)
     values ('00000000-0000-0000-0000-0000001296a1', (select store_number from public.stores order by store_number limit 1))
     on conflict (user_id) do update set store_number = excluded.store_number $$,
  'carts: 本人の行を upsert できる（既存の行を UPDATE する経路）'
);

-- carts_detail: INSERT・DELETE が通り、UPDATE は 42501
select lives_ok(
  $$ insert into public.carts_detail
       (user_id, item_index, product_id, temperature_type_id, size_id, count, subtotal_without_tax)
     values (
       '00000000-0000-0000-0000-0000001296a1', 1,
       (select product_id from public.products where product_name = 'テスト商品 1296 own'),
       (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1296 own'),
       (select size_id from public.sizes where size_name = 'テストサイズ 1296 own'),
       1, 300) $$,
  'carts_detail: 本人の行を INSERT できる'
);

select throws_ok(
  $$ update public.carts_detail set count = 2
      where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  '42501',
  null,
  'carts_detail: 本人の行の UPDATE は、権限が無く 42501 になる'
);

select lives_ok(
  $$ delete from public.carts_detail where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  'carts_detail: 本人の行を DELETE できる'
);

select is(
  (select count(*)::int from public.carts_detail where user_id = '00000000-0000-0000-0000-0000001296a1'),
  0,
  'carts_detail: DELETE で、本人の行が実際に消えている'
);

-- user_fcm_tokens: INSERT・UPDATE・DELETE が通る（lib/data/repository/user_fcm_tokens.dart）
select lives_ok(
  $$ insert into public.user_fcm_tokens (user_id, device_id, fcm_token)
     values ('00000000-0000-0000-0000-0000001296a1', 'device-1296-own', 'token-1296') $$,
  'user_fcm_tokens: 本人の行を INSERT できる'
);

select lives_ok(
  $$ update public.user_fcm_tokens set fcm_token = null
      where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  'user_fcm_tokens: 本人の行を UPDATE できる（signOut 前の FCM トークンを空にする処理と同じ）'
);

select is(
  (select count(*)::int from public.user_fcm_tokens
    where user_id = '00000000-0000-0000-0000-0000001296a1' and fcm_token is null),
  1,
  'user_fcm_tokens: UPDATE で、本人の行の fcm_token が実際に空になっている'
);

select lives_ok(
  $$ delete from public.user_fcm_tokens where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  'user_fcm_tokens: 本人の行を DELETE できる'
);

-- user_nickname: upsert と DELETE が通る（lib/data/repository/nickname_repository.dart:23・:28）
select lives_ok(
  $$ insert into public.user_nickname (user_id, nick_name)
     values ('00000000-0000-0000-0000-0000001296a1', 'nick-before')
     on conflict (user_id) do update set nick_name = excluded.nick_name $$,
  'user_nickname: 本人の行を upsert できる（新規の INSERT の経路）'
);

select lives_ok(
  $$ insert into public.user_nickname (user_id, nick_name)
     values ('00000000-0000-0000-0000-0000001296a1', 'nick-after')
     on conflict (user_id) do update set nick_name = excluded.nick_name $$,
  'user_nickname: 本人の行を upsert できる（既存の行を UPDATE する経路）'
);

select is(
  (select nick_name from public.user_nickname where user_id = '00000000-0000-0000-0000-0000001296a1'),
  'nick-after',
  'user_nickname: upsert の UPDATE で、ニックネームが実際に更新されている'
);

select lives_ok(
  $$ delete from public.user_nickname where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  'user_nickname: 本人の行を DELETE できる'
);

-- user_mail_settings・user_profile_details: INSERT・UPDATE・DELETE は 42501（本人の行でも）
select throws_ok(
  $$ insert into public.user_mail_settings (user_id)
     values ('00000000-0000-0000-0000-0000001296a1') $$,
  '42501',
  null,
  'user_mail_settings: 本人の user_id でも、INSERT は権限が無く 42501 になる'
);

select throws_ok(
  $$ update public.user_mail_settings set is_html_mail = false
      where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  '42501',
  null,
  'user_mail_settings: 本人の行の UPDATE は、権限が無く 42501 になる'
);

select throws_ok(
  $$ delete from public.user_mail_settings where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  '42501',
  null,
  'user_mail_settings: 本人の行の DELETE は、権限が無く 42501 になる（*_deny_delete が効いていなかった穴が塞がる）'
);

select throws_ok(
  $$ insert into public.user_profile_details (user_id)
     values ('00000000-0000-0000-0000-0000001296a1') $$,
  '42501',
  null,
  'user_profile_details: 本人の user_id でも、INSERT は権限が無く 42501 になる'
);

select throws_ok(
  $$ update public.user_profile_details set sex = 1
      where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  '42501',
  null,
  'user_profile_details: 本人の行の UPDATE は、権限が無く 42501 になる'
);

select throws_ok(
  $$ delete from public.user_profile_details where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  '42501',
  null,
  'user_profile_details: 本人の行の DELETE は、権限が無く 42501 になる（*_deny_delete が効いていなかった穴が塞がる）'
);

-- poc_realtime: INSERT が通り、UPDATE・DELETE は 42501
select lives_ok(
  $$ insert into public.poc_realtime (user_id)
     values ('00000000-0000-0000-0000-0000001296a1') $$,
  'poc_realtime: 本人の行を INSERT できる（lib/poc/providers/poc_realtime_provider.dart:142）'
);

select throws_ok(
  $$ update public.poc_realtime set user_id = user_id
      where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  '42501',
  null,
  'poc_realtime: 本人の行の UPDATE は、権限が無く 42501 になる'
);

select throws_ok(
  $$ delete from public.poc_realtime where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  '42501',
  null,
  'poc_realtime: 本人の行の DELETE は、権限が無く 42501 になる'
);

-- TRUNCATE は RLS の対象外だったが、権限で 42501 になる
select throws_ok(
  $$ truncate public.carts $$,
  '42501',
  null,
  'carts: authenticated の TRUNCATE は、権限が無く 42501 になる'
);

-- carts: 本人の行を DELETE できる（lib/data/repository/cart.dart:49）
select lives_ok(
  $$ delete from public.carts where user_id = '00000000-0000-0000-0000-0000001296a1' $$,
  'carts: 本人の行を DELETE できる'
);

reset role;

-- 権限で拒否された DELETE では、本人の mail・profile の行が消えていない（postgres で確かめる）
select is(
  (select count(*)::int from public.user_mail_settings where user_id = '00000000-0000-0000-0000-0000001296a1'),
  1,
  'user_mail_settings: 本人の行は、拒否された DELETE の後も残っている'
);

select is(
  (select count(*)::int from public.user_profile_details where user_id = '00000000-0000-0000-0000-0000001296a1'),
  1,
  'user_profile_details: 本人の行は、拒否された DELETE の後も残っている'
);

select * from finish();

rollback;
