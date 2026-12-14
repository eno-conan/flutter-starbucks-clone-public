-- Issue #1201（段階 2）: orders の UPDATE が RPC だけになっていることのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261102140000_revoke_update_on_orders_stage2.sql と
-- 20261102150000_lock_down_orders_writes.sql（#1214）適用後の状態そのままで通る
-- （一時の GRANT・ポリシーは足さない。権限が誤って付いた場合の防御トリガーの検査は
--   update_store_order_status.test.sql の 6c 以降）。
--
-- 確認すること:
--   - orders に UPDATE（または ALL）のポリシーが無く、anon / authenticated にテーブル・列の UPDATE 権限が無い
--   - SELECT のポリシーと SELECT の権限、RLS の有効化は残っている（INSERT・DELETE は #1214 で閉じた）
--   - authenticated（担当者・注文者本人・無関係な利用者）と anon の直接 UPDATE は、権限で 42501 になる
--     （防御トリガーの 42501 と区別するため、メッセージ「permission denied for table orders」まで確かめる）
--   - service_role は UPDATE できる。ただし防御トリガーのルールは効く
--   - RPC update_store_order_status は、UPDATE 権限が無くても、担当者が pending -> preparing -> provided に進められる
--   - auth.users の削除による orders.user_id の NULL 化（連鎖更新）が動く
begin;

create extension if not exists pgtap with schema extensions;

select plan(33);

-- テストデータ（seed.sql に依存しない。rollback で消える）
-- sa: 店舗 T961 の担当者 / cc: 注文者（T961 の注文を持つ）/ cd: 無関係な利用者
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000000013a1', 'staff-a-1201s2@example.test'),
  ('00000000-0000-0000-0000-0000000013c1', 'customer-c-1201s2@example.test'),
  ('00000000-0000-0000-0000-0000000013d1', 'customer-d-1201s2@example.test');

insert into public.prefectures (name) values ('テスト県 1201 段階2');

insert into public.stores (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude)
values
  ('T961', 'テスト店 1201 段階2', (select id from public.prefectures where name = 'テスト県 1201 段階2'),
   'テスト住所', '2020-01-01', 35.0, 139.0);

insert into public.store_profiles (store_number, user_id)
values ('T961', '00000000-0000-0000-0000-0000000013a1');

-- Q1: pending（RPC で進める）/ Q2: pending（拒否の検査と連鎖更新）/ Q3: pending（service_role で進める）
-- いずれも cc の T961 の注文
insert into public.orders
  (order_id, user_id, order_type, pickup_number, price_without_tax, price_with_tax,
   payment_method, tax_rate, store_number, usage, provided_status)
values
  ('T1201S2-Q1', '00000000-0000-0000-0000-0000000013c1', 1, '9201', 100, 110, 'test', 10, 'T961', 1, 'pending'),
  ('T1201S2-Q2', '00000000-0000-0000-0000-0000000013c1', 1, '9202', 100, 110, 'test', 10, 'T961', 1, 'pending'),
  ('T1201S2-Q3', '00000000-0000-0000-0000-0000000013c1', 1, '9203', 100, 110, 'test', 10, 'T961', 1, 'pending');

-- ---------------------------------------------------------------------------
-- 1. 権限とポリシーの定義（13）
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'orders' and cmd in ('UPDATE', 'ALL')),
  0,
  'orders に UPDATE（または ALL）のポリシーが無い'
);

select ok(
  not has_table_privilege('anon', 'public.orders', 'UPDATE'),
  'anon にテーブルの UPDATE 権限が無い'
);

select ok(
  not has_table_privilege('authenticated', 'public.orders', 'UPDATE'),
  'authenticated にテーブルの UPDATE 権限が無い'
);

-- 列単位の GRANT が残っていないこと（has_table_privilege はテーブル全体の権限しか見ない）
select ok(
  not exists (
    select 1 from pg_attribute a
     where a.attrelid = 'public.orders'::regclass and a.attnum > 0 and not a.attisdropped
       and has_column_privilege('anon', 'public.orders', a.attname, 'UPDATE')
  ),
  'anon にどの列の UPDATE 権限も無い'
);

select ok(
  not exists (
    select 1 from pg_attribute a
     where a.attrelid = 'public.orders'::regclass and a.attnum > 0 and not a.attisdropped
       and has_column_privilege('authenticated', 'public.orders', a.attname, 'UPDATE')
  ),
  'authenticated にどの列の UPDATE 権限も無い'
);

select ok(
  has_table_privilege('service_role', 'public.orders', 'UPDATE'),
  'service_role の UPDATE 権限は残っている'
);

select ok(
  exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'orders' and cmd = 'SELECT'),
  'SELECT のポリシーは残っている'
);

select ok(
  not exists (select 1 from pg_policies
               where schemaname = 'public' and tablename = 'orders' and cmd in ('INSERT', 'ALL')),
  'INSERT（または ALL）のポリシーは無い（#1214 で外した。詳細は orders_write_lockdown.test.sql）'
);

select ok(
  has_table_privilege('authenticated', 'public.orders', 'SELECT')
  and not has_table_privilege('authenticated', 'public.orders', 'INSERT'),
  'authenticated の SELECT 権限は残り、INSERT 権限は無い'
);

select ok(
  not has_table_privilege('authenticated', 'public.orders', 'DELETE'),
  'authenticated の DELETE 権限は無い（#1214 で外した）'
);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.orders'::regclass),
  'orders の RLS は有効のまま'
);

select has_trigger('public', 'orders', 'trg_orders_guard_update', 'orders に防御トリガーが残っている');

select ok(
  not exists (select 1 from pg_policies
               where schemaname = 'public' and tablename = 'orders' and policyname = 'update_own_or_store_orders'),
  'update_own_or_store_orders が無い'
);

-- ---------------------------------------------------------------------------
-- 2. authenticated / anon の直接 UPDATE は、権限で 42501（トリガーに届かない）（7 + 状態の確認 1 = 8）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000013a1","role":"authenticated"}', true);

select throws_ok(
  $$ update public.orders set provided_status = 'preparing' where order_id = 'T1201S2-Q2' $$,
  '42501', 'permission denied for table orders',
  '担当者の直接 UPDATE（正規の遷移 pending -> preparing でも）は権限で拒否される'
);

select throws_ok(
  $$ update public.orders set user_id = '00000000-0000-0000-0000-0000000013d1' where order_id = 'T1201S2-Q2' $$,
  '42501', 'permission denied for table orders',
  '担当者が user_id を書き換えようとすると、権限で拒否される'
);

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000013c1","role":"authenticated"}', true);

select throws_ok(
  $$ update public.orders set price_with_tax = 1 where order_id = 'T1201S2-Q2' $$,
  '42501', 'permission denied for table orders',
  '注文者本人の直接 UPDATE（金額）は権限で拒否される'
);

select throws_ok(
  $$ update public.orders set provided_status = 'preparing' where order_id = 'T1201S2-Q2' $$,
  '42501', 'permission denied for table orders',
  '注文者本人の直接 UPDATE（状態）は権限で拒否される'
);

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000013d1","role":"authenticated"}', true);

select throws_ok(
  $$ update public.orders set provided_status = 'preparing' where order_id = 'T1201S2-Q2' $$,
  '42501', 'permission denied for table orders',
  '無関係な利用者の直接 UPDATE も権限で拒否される（0 行ではなくエラー）'
);

reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ update public.orders set provided_status = 'preparing' where order_id = 'T1201S2-Q2' $$,
  '42501', 'permission denied for table orders',
  'anon の直接 UPDATE は権限で拒否される'
);

select throws_ok(
  $$ update public.orders set provided_status = 'preparing' $$,
  '42501', 'permission denied for table orders',
  'anon の where なしの UPDATE も権限で拒否される'
);

reset role;
select is(
  (select provided_status::text || '/' || price_with_tax || '/' || user_id::text
     from public.orders where order_id = 'T1201S2-Q2'),
  'pending/110/00000000-0000-0000-0000-0000000013c1',
  '拒否された更新は、Q2 に反映されていない'
);

-- ---------------------------------------------------------------------------
-- 3. service_role は UPDATE できる。ただし防御トリガーのルールは効く（1 + 状態 1 + 3 = 5）
-- ---------------------------------------------------------------------------
set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
select set_config('request.jwt.claim.role', 'service_role', true);

select lives_ok(
  $$ update public.orders set provided_status = 'preparing' where order_id = 'T1201S2-Q3' $$,
  'service_role は UPDATE できる（pending -> preparing）'
);

select throws_ok(
  $$ update public.orders set price_with_tax = 1 where order_id = 'T1201S2-Q3' $$,
  '42501', 'orders: 注文の内容は変更できません',
  'service_role でも金額は書き換えられない（防御トリガー）'
);

select throws_ok(
  $$ update public.orders set user_id = '00000000-0000-0000-0000-0000000013d1' where order_id = 'T1201S2-Q3' $$,
  '42501', 'orders: 注文者は変更できません',
  'service_role でも user_id を別の利用者に書き換えられない（防御トリガー）'
);

select throws_ok(
  $$ update public.orders set provided_status = 'pending' where order_id = 'T1201S2-Q3' $$,
  '22023', 'orders: 許可されていない状態の遷移です',
  'service_role でも preparing -> pending に戻せない（防御トリガー）'
);

reset role;
select is(
  (select provided_status::text || '/' || price_with_tax || '/' || user_id::text
     from public.orders where order_id = 'T1201S2-Q3'),
  'preparing/110/00000000-0000-0000-0000-0000000013c1',
  'service_role の更新は状態だけが反映され、金額・user_id は変わっていない'
);

-- ---------------------------------------------------------------------------
-- 4. RPC は UPDATE 権限が無くても通る（SECURITY DEFINER は所有者の権限）（4 + 注文者 1）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000013a1","role":"authenticated"}', true);
select set_config('request.jwt.claim.role', 'authenticated', true);

select lives_ok(
  $$ select public.update_store_order_status('T1201S2-Q1', 'pending', 'preparing') $$,
  '担当者は RPC で pending -> preparing に進められる（UPDATE 権限が無くても）'
);

reset role;
select is(
  (select provided_status::text from public.orders where order_id = 'T1201S2-Q1'),
  'preparing',
  'RPC の後、状態が preparing になっている'
);

set local role authenticated;
select lives_ok(
  $$ select public.update_store_order_status('T1201S2-Q1', 'preparing', 'provided') $$,
  '担当者は RPC で preparing -> provided に進められる'
);

reset role;
select is(
  (select provided_status::text || '/' || price_with_tax || '/' || user_id::text
     from public.orders where order_id = 'T1201S2-Q1'),
  'provided/110/00000000-0000-0000-0000-0000000013c1',
  'RPC の後、状態が provided で、金額・user_id は変わっていない'
);

set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000013c1","role":"authenticated"}', true);
select throws_ok(
  $$ select public.update_store_order_status('T1201S2-Q2', 'pending', 'preparing') $$,
  'P0002', null,
  '注文者本人（担当者ではない）は RPC でも進められない'
);
reset role;

-- ---------------------------------------------------------------------------
-- 5. auth.users の削除による orders.user_id の NULL 化（連鎖更新）は動く（2）
--    連鎖更新はテーブルの所有者として動き、anon / authenticated の UPDATE 権限の撤去の影響を受けない
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.role', '', true);

select lives_ok(
  $$ delete from auth.users where id = '00000000-0000-0000-0000-0000000013c1' $$,
  'auth.users の行を削除できる（orders の ON DELETE SET NULL が権限で止まらない）'
);

select is(
  (select count(*)::int from public.orders
    where order_id in ('T1201S2-Q1', 'T1201S2-Q2', 'T1201S2-Q3') and user_id is null),
  3,
  'ユーザー削除後、cc の 3 件の orders.user_id が NULL になっている'
);

select * from finish();

rollback;
