-- Issue #1201（段階 1・段階 2 の状態で通る）: update_store_order_status と orders の防御トリガー（trg_orders_guard_update）のテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261102120000_add_update_store_order_status_rpc.sql 以降（段階 2 の
-- 20261102140000_revoke_update_on_orders_stage2.sql を含む）で通る。
--
-- 段階 2 の注意:
--   段階 2 で、orders の UPDATE のポリシーと anon / authenticated の UPDATE 権限を外した。
--   そのため、REST 相当（set local role authenticated）の UPDATE は、トリガーに届く前に権限で 42501 になる
--   （その検査は orders_update_lockdown.test.sql）。
--   この test の 7 以降は、防御トリガーが「権限が誤って付いた場合の多層防御」として効くことを確かめる。
--   そのため 6c で、このトランザクションの中だけ、UPDATE 権限と段階 1 の update_own_or_store_orders と
--   同じ USING の一時ポリシーを足す（rollback で消える）。RPC・service_role・連鎖更新の検査（1〜6b・9・10）は、
--   一時の権限を足す前、または権限に依存しない経路なので、段階 2 の状態そのままで行う。
--
-- 確認すること:
--   - RPC の実行権限（anon・PUBLIC は不可）と、本体の本人確認・トリガーの存在
--   - 自店の担当者だけが pending -> preparing -> provided に進められ、他店・注文者本人・未ログインは拒否される
--   - 不正な遷移は 22023、p_from が現在の状態と違うときは 55000
--   - p_from / p_to が NULL の呼び出しは 22023、p_order_id が NULL は P0002（検証と競合の検知を素通りしない）
--   - （多層防御）UPDATE 権限が誤って付いた場合でも、REST 相当の直接 UPDATE で、
--     user_id・金額・store_number の書き換えと、戻す遷移が拒否される（service_role も）
--   - クライアントの判定は実際の DB ロール（current_user）で行う。DB ロールが authenticated のまま
--     request.jwt.claims の role を service_role にする・空にする偽装でも、拒否される
--   - （多層防御）権限が誤って付いた場合でも、担当者の正規の遷移（pending -> preparing -> provided）だけは、トリガーが通す
--   - 担当者が自分の注文の user_id を NULL にする更新は、トリガーで許される（本人の NULL 化。段階 2 の論点）
--   - auth.users の削除による orders.user_id の NULL 化（連鎖更新）は、claims の無い SQL 直実行と同じ状態で、トリガーに止められない
begin;

create extension if not exists pgtap with schema extensions;

select plan(60);

-- テストデータ（seed.sql に依存しない。rollback で消える）
-- sa: 店舗 T951 の担当者 / sb: 店舗 T952 の担当者 / cc: 注文者（T951 の注文を持つ）/ cd: 別の注文者
-- P6 は、担当者 sa 自身の注文（user_id の NULL 化を、RLS を通した状態でトリガー単体として検査するため）
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000000012a1', 'staff-a-1201@example.test'),
  ('00000000-0000-0000-0000-0000000012b1', 'staff-b-1201@example.test'),
  ('00000000-0000-0000-0000-0000000012c1', 'customer-c-1201@example.test'),
  ('00000000-0000-0000-0000-0000000012d1', 'customer-d-1201@example.test');

insert into public.prefectures (name) values ('テスト県 1201');

insert into public.stores (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude)
values
  ('T951', 'テスト店 1201', (select id from public.prefectures where name = 'テスト県 1201'),
   'テスト住所', '2020-01-01', 35.0, 139.0),
  ('T952', 'テスト店 1201 別店', (select id from public.prefectures where name = 'テスト県 1201'),
   'テスト住所', '2020-01-01', 35.0, 139.0);

insert into public.store_profiles (store_number, user_id)
values ('T951', '00000000-0000-0000-0000-0000000012a1'),
       ('T952', '00000000-0000-0000-0000-0000000012b1');

-- P1: pending / P2: pending / P3: provided / P4: preparing（いずれも cc の T951 の注文）/ P5: pending（cd の T952 の注文）
-- P6: pending（sa の T951 の注文）
insert into public.orders
  (order_id, user_id, order_type, pickup_number, price_without_tax, price_with_tax,
   payment_method, tax_rate, store_number, usage, provided_status)
values
  ('T1201-P1', '00000000-0000-0000-0000-0000000012c1', 1, '9101', 100, 110, 'test', 10, 'T951', 1, 'pending'),
  ('T1201-P2', '00000000-0000-0000-0000-0000000012c1', 1, '9102', 100, 110, 'test', 10, 'T951', 1, 'pending'),
  ('T1201-P3', '00000000-0000-0000-0000-0000000012c1', 1, '9103', 100, 110, 'test', 10, 'T951', 1, 'provided'),
  ('T1201-P4', '00000000-0000-0000-0000-0000000012c1', 1, '9104', 100, 110, 'test', 10, 'T951', 1, 'preparing'),
  ('T1201-P5', '00000000-0000-0000-0000-0000000012d1', 1, '9105', 100, 110, 'test', 10, 'T952', 1, 'pending'),
  ('T1201-P6', '00000000-0000-0000-0000-0000000012a1', 1, '9106', 100, 110, 'test', 10, 'T951', 1, 'pending');

-- ---------------------------------------------------------------------------
-- 1. 実行権限: PUBLIC・anon は不可、authenticated・service_role は可（4）
-- ---------------------------------------------------------------------------
select ok(
  not has_function_privilege('anon',
    'public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum)', 'EXECUTE'),
  'anon は EXECUTE できない'
);

select ok(
  not exists (
    select 1
      from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) as a
     where p.oid = 'public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum)'::regprocedure
       and a.grantee = 0
       and a.privilege_type = 'EXECUTE'
  ),
  'PUBLIC には EXECUTE がない'
);

select ok(
  has_function_privilege('authenticated',
    'public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum)', 'EXECUTE'),
  'authenticated は EXECUTE できる'
);

select ok(
  has_function_privilege('service_role',
    'public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum)', 'EXECUTE'),
  'service_role は EXECUTE できる'
);

-- ---------------------------------------------------------------------------
-- 2. 本体の本人確認と、防御トリガーの存在（消されたら気づけるようにする）（2）
-- ---------------------------------------------------------------------------
select matches(
  pg_get_functiondef('public.update_store_order_status(varchar, public.provided_status_enum, public.provided_status_enum)'::regprocedure),
  'auth\.uid\(\)',
  'RPC の本体が auth.uid() で呼び出し元を確認している'
);

select has_trigger('public', 'orders', 'trg_orders_guard_update', 'orders に防御トリガーがある');

-- ---------------------------------------------------------------------------
-- 3. 自店の担当者（sa）が、状態を進められる（4）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012a1","role":"authenticated"}', true);

select lives_ok(
  $$ select public.update_store_order_status('T1201-P1', 'pending', 'preparing') $$,
  '自店の担当者は pending -> preparing に進められる'
);

reset role;
select is(
  (select provided_status::text from public.orders where order_id = 'T1201-P1'),
  'preparing',
  'pending -> preparing の後、状態が preparing になっている'
);

set local role authenticated;
select lives_ok(
  $$ select public.update_store_order_status('T1201-P1', 'preparing', 'provided') $$,
  '自店の担当者は preparing -> provided に進められる'
);

reset role;
select is(
  (select provided_status::text from public.orders where order_id = 'T1201-P1'),
  'provided',
  'preparing -> provided の後、状態が provided になっている'
);

-- ---------------------------------------------------------------------------
-- 4. RPC の実行後も、user_id・金額・store_number は変わらない（1）
-- ---------------------------------------------------------------------------
select is(
  (select user_id::text || '/' || price_without_tax || '/' || price_with_tax || '/' || store_number
     from public.orders where order_id = 'T1201-P1'),
  '00000000-0000-0000-0000-0000000012c1/100/110/T951',
  'RPC の実行後も、user_id・金額・store_number が変わっていない'
);

-- ---------------------------------------------------------------------------
-- 5. 競合・二度押し、他店・本人・未ログイン・存在しない ID（6）
-- ---------------------------------------------------------------------------
set local role authenticated;
select throws_ok(
  $$ select public.update_store_order_status('T1201-P1', 'pending', 'preparing') $$,
  '55000',
  null,
  '現在の状態（provided）が p_from（pending）と違うときは 55000'
);

select throws_ok(
  $$ select public.update_store_order_status('T1201-NOPE', 'pending', 'preparing') $$,
  'P0002',
  null,
  '存在しない注文 ID は P0002'
);

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012b1","role":"authenticated"}', true);
select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'pending', 'preparing') $$,
  'P0002',
  null,
  '他店の担当者は P0002（注文の存在を探らせない）'
);

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012c1","role":"authenticated"}', true);
select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'pending', 'preparing') $$,
  'P0002',
  null,
  '注文者本人（担当者ではない）は P0002'
);

-- ログイン済みの役割だが auth.uid() が NULL（sub が無い）
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'pending', 'preparing') $$,
  '42501',
  null,
  'auth.uid() が NULL のときは 42501'
);

reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'pending', 'preparing') $$,
  '42501',
  null,
  '未ログイン（anon）は EXECUTE の権限で拒否される（42501）'
);
reset role;

-- ---------------------------------------------------------------------------
-- 6. 不正な遷移はすべて 22023（担当者 sa が P2 に対して呼ぶ）。最後に 55000 と状態の確認（8）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012a1","role":"authenticated"}', true);

select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'preparing', 'pending') $$,
  '22023', null, 'preparing -> pending（戻す）は 22023'
);

select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'pending', 'provided') $$,
  '22023', null, 'pending -> provided（飛ばす）は 22023'
);

select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'pending', 'pending') $$,
  '22023', null, 'pending -> pending（同一状態）は 22023'
);

select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'pending', 'cancelled') $$,
  '22023', null, 'pending -> cancelled は 22023'
);

select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'provided', 'preparing') $$,
  '22023', null, 'provided -> preparing（戻す）は 22023'
);

select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'cancelled', 'pending') $$,
  '22023', null, 'cancelled -> pending は 22023'
);

-- 許可された遷移でも、p_from が現在の状態（pending）と違えば 55000
select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'preparing', 'provided') $$,
  '55000', null, 'p_from が現在の状態と違えば 55000（P2 は pending）'
);

reset role;
select is(
  (select provided_status::text from public.orders where order_id = 'T1201-P2'),
  'pending',
  '失敗した呼び出しでは、P2 の状態は変わらない'
);

-- ---------------------------------------------------------------------------
-- 6b. NULL の引数は、遷移の検証と競合の検知を素通りしない（担当者 sa が P2 に対して呼ぶ）（5）
--     PostgREST は JSON の null を渡せる。NULL のままだと比較が NULL になり、22023 も 55000 も出ない
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012a1","role":"authenticated"}', true);

select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', null, 'preparing') $$,
  '22023', null, 'p_from が NULL は 22023'
);

select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', 'pending', null) $$,
  '22023', null, 'p_to が NULL は 22023'
);

select throws_ok(
  $$ select public.update_store_order_status('T1201-P2', null, null) $$,
  '22023', null, 'p_from と p_to が両方 NULL は 22023'
);

select throws_ok(
  $$ select public.update_store_order_status(null, 'pending', 'preparing') $$,
  'P0002', null, 'p_order_id が NULL は P0002（対象の注文がない）'
);

reset role;
select is(
  (select provided_status::text from public.orders where order_id = 'T1201-P2'),
  'pending',
  'NULL の引数の呼び出しでは、P2 の状態は変わらない'
);

-- ---------------------------------------------------------------------------
-- 6c. 多層防御の確認のための一時設定（以降の 7〜8 のため。rollback で消える）
--     段階 2 では、authenticated / anon の UPDATE は権限で止まり、トリガーに届かない。
--     ここでは、権限が誤って付いた場合（将来の GRANT や、ポリシーの再作成）でも、
--     防御トリガーが効くことを確かめる。そのため、このトランザクションの中だけ、
--     UPDATE 権限と、段階 1 の update_own_or_store_orders と同じ USING の一時ポリシーを足す。
-- ---------------------------------------------------------------------------
grant update on table public.orders to authenticated, anon;

create policy tmp_test_update_own_or_store_orders
  on public.orders
  as permissive
  for update
  to public
  using ((
    ((select auth.uid()) = user_id)
    or (exists (
      select 1
        from public.store_profiles
       where store_profiles.user_id = (select auth.uid())
         and store_profiles.store_number = orders.store_number
    ))
  ));

-- ---------------------------------------------------------------------------
-- 7. （多層防御）REST 相当の直接 UPDATE: 担当者・注文者本人の不正な更新は、トリガーが拒否する
--    段階 2 では権限で止まる。ここでは、権限が誤って付いた場合の多層防御を確かめる
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012a1","role":"authenticated"}', true);

select throws_ok(
  $$ update public.orders set user_id = '00000000-0000-0000-0000-0000000012d1' where order_id = 'T1201-P2' $$,
  '42501', null, '担当者が user_id を別の利用者に書き換えられない'
);

select throws_ok(
  $$ update public.orders set user_id = null where order_id = 'T1201-P2' $$,
  '42501', null, '担当者（注文者ではない）が user_id を NULL にできない'
);

select throws_ok(
  $$ update public.orders set price_with_tax = 1 where order_id = 'T1201-P2' $$,
  '42501', null, '担当者が金額を書き換えられない'
);

select throws_ok(
  $$ update public.orders set provided_status = 'pending' where order_id = 'T1201-P3' $$,
  '22023', null, '担当者が provided -> pending に戻せない（Push の再送を防ぐ）'
);

select throws_ok(
  $$ update public.orders set provided_status = 'pending' where order_id = 'T1201-P4' $$,
  '22023', null, '担当者が preparing -> pending に戻せない'
);

select throws_ok(
  $$ update public.orders set provided_status = 'cancelled' where order_id = 'T1201-P2' $$,
  '22023', null, '担当者が cancelled にできない'
);

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012c1","role":"authenticated"}', true);

select throws_ok(
  $$ update public.orders set price_with_tax = 1 where order_id = 'T1201-P2' $$,
  '42501', null, '注文者本人が金額を書き換えられない'
);

select throws_ok(
  $$ update public.orders set store_number = 'T952' where order_id = 'T1201-P2' $$,
  '42501', null, '注文者本人が store_number を書き換えられない'
);

select throws_ok(
  $$ update public.orders set provided_status = 'preparing' where order_id = 'T1201-P2' $$,
  '42501', null, '注文者本人（担当者ではない）が状態を進められない'
);

-- 他店の担当者・他人の更新は、一時ポリシー（RLS）で 0 行になる
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012b1","role":"authenticated"}', true);
select lives_ok(
  $$ update public.orders set provided_status = 'preparing' where order_id = 'T1201-P2' $$,
  '他店の担当者の更新は、RLS で対象の行が無く、エラーにならない'
);

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012d1","role":"authenticated"}', true);
select lives_ok(
  $$ update public.orders set price_with_tax = 1 where order_id = 'T1201-P2' $$,
  '他人（注文者でも担当者でもない）の更新は、RLS で対象の行が無く、エラーにならない'
);

reset role;

select is(
  (select provided_status::text || '/' || price_with_tax || '/' || store_number
     from public.orders where order_id = 'T1201-P2'),
  'pending/110/T951',
  '他店の担当者・他人の更新は、P2 に反映されていない'
);

-- ---------------------------------------------------------------------------
-- 7b. JWT の偽装に対して、判定が外れない（6 + 状態の確認 1 = 7）
--     （6c の一時の権限・ポリシーがある状態。権限が誤って付いた場合の多層防御）
--     クライアントかどうかは実際の DB ロール（current_user）で判定する。DB ロールは authenticated のまま、
--     request.jwt.claims（と request.jwt.claim.role）の role を service_role にする・空にしても、拒否される。
--     sub は残す（無いと auth.uid() が NULL になり、RLS で 0 行になって検査にならない）
-- ---------------------------------------------------------------------------
set local role authenticated;

-- (a) 注文者本人 cc（担当者ではない）が、自分の注文を pending -> preparing にしようとする
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012c1","role":"service_role"}', true);
select set_config('request.jwt.claim.role', 'service_role', true);
select throws_ok(
  $$ update public.orders set provided_status = 'preparing' where order_id = 'T1201-P2' $$,
  '42501', null, '偽装（role=service_role）でも、注文者本人は自分の注文を pending -> preparing にできない'
);

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000012c1"}', true);
select set_config('request.jwt.claim.role', '', true);
select throws_ok(
  $$ update public.orders set provided_status = 'preparing' where order_id = 'T1201-P2' $$,
  '42501', null, '偽装（role なし）でも、注文者本人は自分の注文を pending -> preparing にできない'
);

-- (b) 担当者 sa が、user_id を書き換えようとする（P4 は cc の注文）
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012a1","role":"service_role"}', true);
select set_config('request.jwt.claim.role', 'service_role', true);
select throws_ok(
  $$ update public.orders set user_id = '00000000-0000-0000-0000-0000000012d1' where order_id = 'T1201-P4' $$,
  '42501', null, '偽装（role=service_role）でも、担当者は user_id を別の利用者に書き換えられない'
);
select throws_ok(
  $$ update public.orders set user_id = null where order_id = 'T1201-P4' $$,
  '42501', null, '偽装（role=service_role）でも、担当者（注文者ではない）は user_id を NULL にできない'
);

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000012a1"}', true);
select set_config('request.jwt.claim.role', '', true);
select throws_ok(
  $$ update public.orders set user_id = '00000000-0000-0000-0000-0000000012d1' where order_id = 'T1201-P4' $$,
  '42501', null, '偽装（role なし）でも、担当者は user_id を別の利用者に書き換えられない'
);
select throws_ok(
  $$ update public.orders set user_id = null where order_id = 'T1201-P4' $$,
  '42501', null, '偽装（role なし）でも、担当者（注文者ではない）は user_id を NULL にできない'
);

reset role;
select is(
  (select p2.provided_status::text || '/' || p4.user_id::text
     from public.orders p2, public.orders p4
    where p2.order_id = 'T1201-P2' and p4.order_id = 'T1201-P4'),
  'pending/00000000-0000-0000-0000-0000000012c1',
  '偽装された更新は、P2 の状態にも P4 の user_id にも反映されていない'
);

-- ---------------------------------------------------------------------------
-- 7c. 担当者が自分の注文の user_id を NULL にする更新は、トリガーで許される（2 + 1）
--     注文者本人（担当者でない cc）が自分の user_id を NULL にする更新は、トリガーの前に RLS で止まる
--     （段階 1 の update_own_or_store_orders と同じ一時ポリシーは WITH CHECK が無く、USING が新しい行にも使われる。
--     NULL の行は本人の行でなくなる）。
--     そのためトリガー単体の検査は、RLS を通る担当者 sa 自身の注文（P6）で行う。
--     この「本人が自分の user_id を NULL にできる」挙動は、権限が誤って付いた場合のトリガー単体の挙動。
--     段階 2 の本番では、権限で止まる（orders_update_lockdown.test.sql）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012c1","role":"authenticated"}', true);
select throws_ok(
  $$ update public.orders set user_id = null where order_id = 'T1201-P2' $$,
  '42501', null, '担当者でない注文者本人の user_id の NULL 化は、RLS（WITH CHECK 相当）で止まる'
);

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012a1","role":"authenticated"}', true);
select lives_ok(
  $$ update public.orders set user_id = null where order_id = 'T1201-P6' $$,
  '担当者が自分の注文の user_id を NULL にする更新は、トリガーで許される（auth.uid() = OLD.user_id）'
);

reset role;
select is(
  (select user_id from public.orders where order_id = 'T1201-P6'),
  null,
  '本人の更新で、P6 の user_id が NULL になっている'
);

-- ---------------------------------------------------------------------------
-- 8. （多層防御）権限が誤って付いた場合でも、担当者の正規の遷移（pending -> preparing -> provided）は、
--    トリガーが通す（3）。トリガーが担当者の正規の遷移まで止めていないことの確認。
--    段階 1 の「旧アプリ相当の REST 更新が通る」検査は、段階 2 の本番では成立しない（権限で 42501。
--    orders_update_lockdown.test.sql）ため、この意味に変えた
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000012a1","role":"authenticated"}', true);

select lives_ok(
  $$ update public.orders set provided_status = 'preparing' where order_id = 'T1201-P2' $$,
  '多層防御: 担当者の直接 UPDATE pending -> preparing を、トリガーが通す'
);

reset role;
select is(
  (select provided_status::text from public.orders where order_id = 'T1201-P2'),
  'preparing',
  '直接 UPDATE の後、状態が preparing になっている'
);

set local role authenticated;
select lives_ok(
  $$ update public.orders set provided_status = 'provided' where order_id = 'T1201-P2' $$,
  '多層防御: 担当者の直接 UPDATE preparing -> provided を、トリガーが通す'
);
reset role;

-- ---------------------------------------------------------------------------
-- 9. service_role でも、金額・user_id（NULL 以外）の変更と、戻す遷移は拒否される（3）
-- ---------------------------------------------------------------------------
set local role service_role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
select set_config('request.jwt.claim.role', 'service_role', true);

select throws_ok(
  $$ update public.orders set price_with_tax = 1 where order_id = 'T1201-P5' $$,
  '42501', null, 'service_role でも金額を書き換えられない'
);

select throws_ok(
  $$ update public.orders set user_id = '00000000-0000-0000-0000-0000000012c1' where order_id = 'T1201-P5' $$,
  '42501', null, 'service_role でも user_id を別の利用者に書き換えられない'
);

select throws_ok(
  $$ update public.orders set provided_status = 'pending' where order_id = 'T1201-P3' $$,
  '22023', null, 'service_role でも provided -> pending に戻せない'
);
reset role;

-- ---------------------------------------------------------------------------
-- 10. auth.users の削除で orders.user_id が NULL になる（連鎖更新はトリガーに止められない）（2）
--     連鎖更新はテーブルの所有者として動く。claims に service_role が残らないよう、削除の前に消し、
--     claims の無い SQL 直実行（postgres）と同じ状態にする
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '', true);
select set_config('request.jwt.claim.role', '', true);
select lives_ok(
  $$ delete from auth.users where id = '00000000-0000-0000-0000-0000000012c1' $$,
  'auth.users の行を削除できる（orders の ON DELETE SET NULL がトリガーに止められない）'
);

select is(
  (select user_id from public.orders where order_id = 'T1201-P3'),
  null,
  'ユーザー削除後、orders.user_id が NULL になっている'
);

select * from finish();

rollback;
