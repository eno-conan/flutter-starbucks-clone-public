-- Issue #1355: create_order_with_details の e チケット割引（p_user_ticket_id）のテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261121100000_apply_eticket_discount_to_orders.sql が適用済みであること（seed.sql にも依存しない）。
--
-- 期待値は仕様（設計書 0014 と Issue #1355 の決定事項）から書いている:
--   - 割引は会計の最後に 1 回だけ引く。割引前の税込 T0 = A + floor(A × 税率 / 100)。割引額 = min(定義の額, T0)
--   - 割引後の税込 T = T0 − 割引額。税抜 = floor(T × 100 / (100 + 税率))
--   - 渡された税込・税抜が T・税抜と違えば拒否（22023）。チケットは使用済みにならない
--   - 本人の・未使用の・期限内の・割引の定義があるチケットだけ使える
--   - 注文の保存と同じトランザクションで、チケットが使用済みになる
--   - p_user_ticket_id を省略すると、これまでと同じ（旧アプリの経路）
begin;

create extension if not exists pgtap with schema extensions;

select plan(26);

-- A: 通常の割引 / B: 小計を超える割引 / C: 拒否の確認・旧アプリの経路 / D: 8% の注文（持ち帰り）/ E: 他人
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000001355a1', 'eticket-a-1355@example.test'),
  ('00000000-0000-0000-0000-0000001355b1', 'eticket-b-1355@example.test'),
  ('00000000-0000-0000-0000-0000001355c1', 'eticket-c-1355@example.test'),
  ('00000000-0000-0000-0000-0000001355d1', 'eticket-d-1355@example.test'),
  ('00000000-0000-0000-0000-0000001355e1', 'eticket-e-1355@example.test');

insert into public.prefectures (name) values ('テスト県 1355');

insert into public.stores (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude)
values
  ('T955', 'テスト店 1355', (select id from public.prefectures where name = 'テスト県 1355'),
   'テスト住所', '2020-01-01', 35.0, 139.0);

insert into public.temperature_types (type_name) values ('テスト温度 1355');
insert into public.sizes (size_name) values ('テストサイズ 1355');
insert into public.products (product_name) values ('テスト商品 1355');

-- 商品マスタ: 価格 300
insert into public.product_sizes (product_id, size_id, price)
select (select product_id from public.products where product_name = 'テスト商品 1355'), s.size_id, 300
  from public.sizes s where s.size_name = 'テストサイズ 1355';

-- 交換商品: 割引 300 / 割引 5000（小計を超える）/ 割引の定義なし
insert into public.star_rewards_exchange_items (short_name, name, points, discount_amount)
values
  ('テスト割引300 1355', 'テスト割引 300 1355', 90, 300),
  ('テスト割引5000 1355', 'テスト割引 5000 1355', 400, 5000),
  ('テスト定義なし 1355', 'テスト定義なし 1355', 400, null);

-- e チケット（superuser で直接入れる）
--   A: 有効 2 枚（A1・A2）、使用済み 1 枚、期限切れ 1 枚 / B: 5000 の 1 枚 / C: 有効 1 枚（拒否の確認用）と、定義なしの 1 枚 / D: 有効 1 枚 / E: 他人のチケット 1 枚
insert into public.user_tickets (user_id, ticket_type, definition_id, expired_at, is_used)
select u.uid::uuid, 'STAR_REWARD', i.id, now() + interval '30 days', false
  from (values ('00000000-0000-0000-0000-0000001355a1'), ('00000000-0000-0000-0000-0000001355a1'),
               ('00000000-0000-0000-0000-0000001355c1'), ('00000000-0000-0000-0000-0000001355d1'),
               ('00000000-0000-0000-0000-0000001355e1')) as u(uid)
  cross join (select id from public.star_rewards_exchange_items where short_name = 'テスト割引300 1355') i;

insert into public.user_tickets (user_id, ticket_type, definition_id, expired_at, is_used)
values
  ('00000000-0000-0000-0000-0000001355a1', 'STAR_REWARD',
   (select id from public.star_rewards_exchange_items where short_name = 'テスト割引300 1355'), now() + interval '30 days', true),
  ('00000000-0000-0000-0000-0000001355a1', 'STAR_REWARD',
   (select id from public.star_rewards_exchange_items where short_name = 'テスト割引300 1355'), now() - interval '1 day', false),
  ('00000000-0000-0000-0000-0000001355b1', 'STAR_REWARD',
   (select id from public.star_rewards_exchange_items where short_name = 'テスト割引5000 1355'), now() + interval '30 days', false),
  ('00000000-0000-0000-0000-0000001355c1', 'STAR_REWARD',
   (select id from public.star_rewards_exchange_items where short_name = 'テスト定義なし 1355'), now() + interval '30 days', false);

-- 明細 1 件の JSON（価格 300 の商品）
create function public.t1355_detail(p_count integer, p_subtotal integer)
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'product_id', (select product_id from public.products where product_name = 'テスト商品 1355'),
    'temperature_type_id', (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1355'),
    'size_id', (select size_id from public.sizes where size_name = 'テストサイズ 1355'),
    'count', p_count,
    'subtotal_without_tax', p_subtotal)
$$;
grant execute on function public.t1355_detail(integer, integer) to authenticated;

-- チケットの ID を、利用者と使用状況で引く補助
create function public.t1355_ticket(p_user text, p_kind text)
returns integer language sql stable as $$
  select ut.id
    from public.user_tickets ut
    join public.star_rewards_exchange_items i on i.id = ut.definition_id
   where ut.user_id = p_user::uuid
     and ((p_kind = 'unused'  and not ut.is_used and ut.expired_at > now() and i.discount_amount is not null)
       or (p_kind = 'used'    and ut.is_used)
       or (p_kind = 'expired' and not ut.is_used and ut.expired_at <= now())
       or (p_kind = 'nodef'   and i.discount_amount is null))
   order by ut.id
   limit 1
$$;
grant execute on function public.t1355_ticket(text, text) to authenticated;

-- チケットの ID を、利用者と使用状況で引いておく（superuser で。RLS で他人のチケットが見えなくなる前に）
create temp table _t1355 as
  select 'a_unused'::text as tag, public.t1355_ticket('00000000-0000-0000-0000-0000001355a1', 'unused') as id
  union all select 'a_used',    public.t1355_ticket('00000000-0000-0000-0000-0000001355a1', 'used')
  union all select 'a_expired', public.t1355_ticket('00000000-0000-0000-0000-0000001355a1', 'expired')
  union all select 'b_unused',  public.t1355_ticket('00000000-0000-0000-0000-0000001355b1', 'unused')
  union all select 'c_nodef',   public.t1355_ticket('00000000-0000-0000-0000-0000001355c1', 'nodef')
  union all select 'd_unused',  public.t1355_ticket('00000000-0000-0000-0000-0000001355d1', 'unused')
  union all select 'e_unused',  public.t1355_ticket('00000000-0000-0000-0000-0000001355e1', 'unused');
grant select on _t1355 to authenticated;

select is(
  (select count(*)::int from pg_proc where pronamespace = 'public'::regnamespace and proname = 'create_order_with_details'),
  1,
  'create_order_with_details のオーバーロードは 1 つ'
);

select ok(
  not has_function_privilege('anon',
    'public.create_order_with_details(varchar, varchar, smallint, smallint, varchar, integer, integer, varchar, jsonb, smallint, integer)',
    'EXECUTE'),
  'anon は実行できない'
);

-- ---------------------------------------------------------------------------
-- A: 600 円の注文（明細 300 × 2。店内 10%）に、300 円の e チケット
--    T0 = 600 + 60 = 660、割引 300、T = 360、税抜 = floor(360 × 100 / 110) = 327
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001355a1","role":"authenticated"}', true);
set local role authenticated;

-- 金額の不一致（税込を割引前の 660 で送る）は拒否され、チケットは使用済みにならない
select throws_ok(
  $$ select public.create_order_with_details('T1355-A-BAD1', 'T955', 1::smallint, 1::smallint, '9551', 327, 660,
       'クレジットカード', jsonb_build_array(public.t1355_detail(2, 600)), 10::smallint,
       (select id from _t1355 where tag = 'a_unused')) $$,
  '22023',
  '税込金額が e チケットの割引後の金額と一致しません',
  'A: 税込が割引後（360）と違うと拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1355-A-BAD2', 'T955', 1::smallint, 1::smallint, '9551', 600, 360,
       'クレジットカード', jsonb_build_array(public.t1355_detail(2, 600)), 10::smallint,
       (select id from _t1355 where tag = 'a_unused')) $$,
  '22023',
  '税抜金額が e チケットの割引後の金額と一致しません',
  'A: 税抜が割引後（327）と違うと拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1355-A-USED', 'T955', 1::smallint, 1::smallint, '9551', 327, 360,
       'クレジットカード', jsonb_build_array(public.t1355_detail(2, 600)), 10::smallint,
       (select id from _t1355 where tag = 'a_used')) $$,
  '22023',
  'この e チケットは使用済みです',
  'A: 使用済みのチケットは使えない'
);

select throws_ok(
  $$ select public.create_order_with_details('T1355-A-EXP', 'T955', 1::smallint, 1::smallint, '9551', 327, 360,
       'クレジットカード', jsonb_build_array(public.t1355_detail(2, 600)), 10::smallint,
       (select id from _t1355 where tag = 'a_expired')) $$,
  '22023',
  'この e チケットは有効期限が切れています',
  'A: 期限切れのチケットは使えない'
);

select throws_ok(
  $$ select public.create_order_with_details('T1355-A-OTHER', 'T955', 1::smallint, 1::smallint, '9551', 327, 360,
       'クレジットカード', jsonb_build_array(public.t1355_detail(2, 600)), 10::smallint,
       (select id from _t1355 where tag = 'e_unused')) $$,
  '22023',
  'e チケットが見つかりません',
  'A: 他人（E）のチケットは使えない'
);

select throws_ok(
  $$ select public.create_order_with_details('T1355-A-NONE', 'T955', 1::smallint, 1::smallint, '9551', 327, 360,
       'クレジットカード', jsonb_build_array(public.t1355_detail(2, 600)), 10::smallint, -1) $$,
  '22023',
  'e チケットが見つかりません',
  'A: 存在しないチケット ID は使えない'
);

reset role;

select is(
  (select count(*)::int from public.orders where user_id = '00000000-0000-0000-0000-0000001355a1'),
  0,
  'A: 拒否された注文は、1 件も残らない'
);

select is(
  (select count(*)::int from public.user_tickets
    where user_id = '00000000-0000-0000-0000-0000001355a1' and not is_used and expired_at > now()),
  2,
  'A: 拒否のあとも、有効なチケットは 2 枚のまま（使用済みにならない）'
);

-- 正しい金額: 成功する
set local role authenticated;

select lives_ok(
  $$ select public.create_order_with_details('T1355-A-OK', 'T955', 1::smallint, 1::smallint, '9551', 327, 360,
       'クレジットカード', jsonb_build_array(public.t1355_detail(2, 600)), 10::smallint,
       (select id from _t1355 where tag = 'a_unused')) $$,
  'A: 正しい割引後の金額（税抜 327・税込 360）で、注文できる'
);

reset role;

select is(
  (select price_with_tax * 1000 + price_without_tax from public.orders where order_id = 'T1355-A-OK'),
  360327,
  'A: orders には、割引後の税込 360・税抜 327 が保存される'
);

select is(
  (select e_ticket_discount_amount from public.orders where order_id = 'T1355-A-OK'),
  300,
  'A: orders.e_ticket_discount_amount は 300'
);

select is(
  (select count(*)::int from public.orders o join public.user_tickets ut on ut.id = o.user_ticket_id
    where o.order_id = 'T1355-A-OK' and ut.is_used and ut.used_at is not null),
  1,
  'A: 使ったチケットが、同じトランザクションで使用済み（used_at つき）になる'
);

select is(
  (select subtotal_without_tax from public.orders_detail where order_id = 'T1355-A-OK'),
  600,
  'A: 明細はマスタ価格のまま（割引は明細に配らない）'
);

-- 同じチケットの 2 回目は使えない（使用済み）
set local role authenticated;

select throws_ok(
  $$ select public.create_order_with_details('T1355-A-AGAIN', 'T955', 1::smallint, 1::smallint, '9551', 327, 360,
       'クレジットカード', jsonb_build_array(public.t1355_detail(2, 600)), 10::smallint,
       (select user_ticket_id from public.orders where order_id = 'T1355-A-OK')) $$,
  '22023',
  'この e チケットは使用済みです',
  'A: 使ったチケットを、もう一度は使えない'
);

reset role;

-- ---------------------------------------------------------------------------
-- B: 小計（300 円・税込 330）を超える 5000 円の e チケット → 0 円まで下げる
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001355b1","role":"authenticated"}', true);
set local role authenticated;

select lives_ok(
  $$ select public.create_order_with_details('T1355-B-ZERO', 'T955', 1::smallint, 1::smallint, '9552', 0, 0,
       'クレジットカード', jsonb_build_array(public.t1355_detail(1, 300)), 10::smallint,
       (select id from _t1355 where tag = 'b_unused')) $$,
  'B: 割引額が小計を超えると、0 円の注文になる'
);

reset role;

select is(
  (select price_with_tax * 1000 + price_without_tax from public.orders where order_id = 'T1355-B-ZERO'),
  0,
  'B: 0 円の注文の税込・税抜は 0'
);

select is(
  (select e_ticket_discount_amount from public.orders where order_id = 'T1355-B-ZERO'),
  330,
  'B: 割引額は、定義（5000）ではなく、実際に引いた 330（割引前の税込）'
);

-- ---------------------------------------------------------------------------
-- C: 割引の定義が無いチケットは使えない / チケットなしは、これまでどおり
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001355c1","role":"authenticated"}', true);
set local role authenticated;

select throws_ok(
  $$ select public.create_order_with_details('T1355-C-NODEF', 'T955', 1::smallint, 1::smallint, '9553', 300, 330,
       'クレジットカード', jsonb_build_array(public.t1355_detail(1, 300)), 10::smallint,
       (select id from _t1355 where tag = 'c_nodef')) $$,
  '22023',
  'この e チケットはモバイルオーダーで使えません',
  'C: 割引の定義が無い交換商品のチケットは使えない'
);

-- p_user_ticket_id を省略（旧アプリの経路）: これまでどおり、割引前の金額で通る
select lives_ok(
  $$ select public.create_order_with_details('T1355-C-OLD', 'T955', 1::smallint, 1::smallint, '9553', 300, 330,
       'クレジットカード', jsonb_build_array(public.t1355_detail(1, 300)), 10::smallint) $$,
  'C: p_user_ticket_id を省略すると、これまでどおり注文できる'
);

-- 旧アプリの経路の検査は、そのまま（税込が合わないと拒否）
select throws_ok(
  $$ select public.create_order_with_details('T1355-C-OLDBAD', 'T955', 1::smallint, 1::smallint, '9553', 300, 300,
       'クレジットカード', jsonb_build_array(public.t1355_detail(1, 300)), 10::smallint) $$,
  '22023',
  '税込金額が税抜金額と税率から計算した値と一致しません',
  'C: チケットなしの注文は、これまでの金額の検査のまま'
);

-- チケットなしで 0 円は、これまでどおり拒否
select throws_ok(
  $$ select public.create_order_with_details('T1355-C-ZERO', 'T955', 1::smallint, 1::smallint, '9553', 0, 0,
       'クレジットカード', jsonb_build_array(public.t1355_detail(1, 300)), 10::smallint) $$,
  '22023',
  '税抜金額は 0 より大きい値で指定してください',
  'C: チケットなしでは、0 円の注文は拒否される'
);

reset role;

select is(
  (select count(*)::int from public.orders where order_id = 'T1355-C-OLD' and user_ticket_id is null and e_ticket_discount_amount is null),
  1,
  'C: チケットなしの注文は、user_ticket_id・割引額が NULL'
);

-- ---------------------------------------------------------------------------
-- D: 持ち帰り（8%）: 300 円の注文に 300 円の e チケット
--    T0 = 300 + floor(300 × 8 / 100) = 324、割引 300、T = 24、税抜 = floor(24 × 100 / 108) = 22
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000001355d1","role":"authenticated"}', true);
set local role authenticated;

select lives_ok(
  $$ select public.create_order_with_details('T1355-D-OK', 'T955', 2::smallint, 1::smallint, '9554', 22, 24,
       'クレジットカード', jsonb_build_array(public.t1355_detail(1, 300)), 8::smallint,
       (select id from _t1355 where tag = 'd_unused')) $$,
  'D: 持ち帰り（8%）でも、割引後の税込 24・税抜 22 で注文できる'
);

reset role;

select is(
  (select price_with_tax * 1000 + price_without_tax from public.orders where order_id = 'T1355-D-OK'),
  24022,
  'D: orders には、税込 24・税抜 22 が保存される'
);

select * from finish();
rollback;
