-- Issue #1214（段階 B）: create_order_with_details の入力の検証のテスト
-- （#1256: 商品数の上限 10 点を含む。頻度制限は create_order_with_details_rate_limit.test.sql）
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261106100000_reword_order_limit_errors.sql 適用後の状態そのままで通る
-- （seed.sql にも依存しない）。
--
-- 確認すること:
--   - 実行権限: anon・PUBLIC は不可、authenticated・service_role は可。オーバーロードは 1 つ
--   - anon は RPC を呼べない（42501）
--   - 違反（41 通り）は、日本語の分かりやすい文言で拒否される。38 通りは ERRCODE 22023、商品数の上限の 3 通りは ORD01（#1262）
--     明細の形（配列・要素・count・subtotal_without_tax）、税抜金額、明細の合計、usage と税率、
--     税額（p_tax_rate が NULL のときも）、支払方法、受取番号
--     商品数の上限（#1256）: 合計 10 点まで（1 明細 count 11・11 明細・count 999999999 を拒否。10 点ちょうどは通る）
--     商品マスタとの照合（#1248）: 単価の偽装・小計 0・マスタに無い組合せ・割り切れない小計（価格の不一致）・
--     product_id が文字列・size_id が無い・桁あふれ（BIGINT で比較）・価格 0 のマスタ
--   - 同じ (product_id, size_id) が複数の明細に出ても注文でき、単価はそれぞれマスタの価格
--   - 前提の守り: product_sizes は RLS が有効で書き込みのポリシーが無い（価格の書き換えを RLS で防ぐ）
--   - 拒否された注文の行は orders / orders_detail に残らない
--   - 明細は 100 件まで（101 件は拒否。100 件は点数の上限に当たるため、10 件・10 点ちょうどが通る）。count・小計は 9 桁まで。1e2 は 100 に正規化されて通り、1.0 は拒否
--   - 正常系: 店内 10%・持ち帰り 8%・ドライブスルー 8%、p_tax_rate あり / NULL、端数は切り捨て。
--     orders.tax_rate には期待税率が保存され、明細の単価は商品マスタの価格になる
--     （クライアントが送る unit_price_without_tax は無視される）
begin;

create extension if not exists pgtap with schema extensions;

select plan(74);

-- テストデータ（rollback で消える）
insert into auth.users (id, email)
values
  ('00000000-0000-0000-0000-0000000014e1', 'customer-1214b@example.test'),
  ('00000000-0000-0000-0000-0000000014e2', 'customer-1214b-2@example.test'),
  ('00000000-0000-0000-0000-0000000014e3', 'customer-1214b-3@example.test');
-- 頻度制限（1 時間に 3 件。#1256）のため、成功する注文は 3 件ずつ別の利用者に分ける

insert into public.prefectures (name) values ('テスト県 1214B');

insert into public.stores (store_number, store_name, prefecture_id, address, opening_date, latitude, longitude)
values
  ('T981', 'テスト店 1214B', (select id from public.prefectures where name = 'テスト県 1214B'),
   'テスト住所', '2020-01-01', 35.0, 139.0);

insert into public.temperature_types (type_name) values ('テスト温度 1214B');
insert into public.sizes (size_name)
values
  ('テストサイズ 1214B'),        -- 価格 300（2 引数の補助が使う）
  ('テストサイズ 1214B-400'),
  ('テストサイズ 1214B-1001'),
  ('テストサイズ 1214B-999'),
  ('テストサイズ 1214B-1'),
  ('テストサイズ 1214B-100'),
  ('テストサイズ 1214B-1500000000'),  -- 価格 1,500,000,000（count × 価格が INTEGER を超える桁あふれ用）
  ('テストサイズ 1214B-0'),       -- 価格 0（価格 0 の商品は注文できない）
  ('テストサイズ 1214B-none');   -- 商品マスタに行が無いサイズ
insert into public.products (product_name) values ('テスト商品 1214B');

-- 商品マスタ（#1248: 明細の小計は product_sizes.price × 数量と照合される）
-- テスト商品 × 各サイズの価格。サイズ名の末尾の数字が価格。'-none' には行を入れない
insert into public.product_sizes (product_id, size_id, price)
select (select product_id from public.products where product_name = 'テスト商品 1214B'),
       s.size_id, v.price
  from (values ('テストサイズ 1214B', 300),
               ('テストサイズ 1214B-400', 400),
               ('テストサイズ 1214B-1001', 1001),
               ('テストサイズ 1214B-999', 999),
               ('テストサイズ 1214B-1', 1),
               ('テストサイズ 1214B-100', 100),
               ('テストサイズ 1214B-1500000000', 1500000000),
               ('テストサイズ 1214B-0', 0)) as v(size_name, price)
  join public.sizes s on s.size_name = v.size_name;

-- 明細 1 件の JSON を作る補助（rollback で消える）。サイズは価格 300 のもの
create function public.t1214b_detail(p_count integer, p_subtotal integer)
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'product_id', (select product_id from public.products where product_name = 'テスト商品 1214B'),
    'temperature_type_id', (select temperature_type_id from public.temperature_types where type_name = 'テスト温度 1214B'),
    'size_id', (select size_id from public.sizes where size_name = 'テストサイズ 1214B'),
    'count', p_count,
    'subtotal_without_tax', p_subtotal)
$$;
grant execute on function public.t1214b_detail(integer, integer) to anon, authenticated;

-- サイズを価格で選ぶ版（サイズ名 'テストサイズ 1214B-<価格>'。マスタ価格 = p_price）
create function public.t1214b_detail(p_count integer, p_subtotal integer, p_price integer)
returns jsonb language sql stable as $$
  select jsonb_set(public.t1214b_detail(p_count, p_subtotal), '{size_id}',
    to_jsonb((select size_id from public.sizes where size_name = 'テストサイズ 1214B-' || p_price)))
$$;
grant execute on function public.t1214b_detail(integer, integer, integer) to anon, authenticated;

create temp table _t1214b_before as
  select (select count(*)::int from public.orders) as orders_n,
         (select count(*)::int from public.orders_detail) as detail_n;

-- ---------------------------------------------------------------------------
-- 1. 実行権限とオーバーロード（5）
-- ---------------------------------------------------------------------------
select ok(
  not has_function_privilege('anon', 'public.create_order_with_details(varchar, varchar, smallint, smallint, varchar, integer, integer, varchar, jsonb, smallint, integer)', 'EXECUTE'),
  'anon は create_order_with_details を EXECUTE できない'
);

select ok(
  not exists (
    select 1
      from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) as a
     where p.oid = 'public.create_order_with_details(varchar, varchar, smallint, smallint, varchar, integer, integer, varchar, jsonb, smallint, integer)'::regprocedure
       and a.grantee = 0
       and a.privilege_type = 'EXECUTE'
  ),
  'PUBLIC に create_order_with_details の EXECUTE が無い'
);

select ok(
  has_function_privilege('authenticated', 'public.create_order_with_details(varchar, varchar, smallint, smallint, varchar, integer, integer, varchar, jsonb, smallint, integer)', 'EXECUTE'),
  'authenticated は create_order_with_details を EXECUTE できる'
);

select ok(
  has_function_privilege('service_role', 'public.create_order_with_details(varchar, varchar, smallint, smallint, varchar, integer, integer, varchar, jsonb, smallint, integer)', 'EXECUTE'),
  'service_role は create_order_with_details を EXECUTE できる'
);

select is(
  (select count(*)::int from pg_proc
    where pronamespace = 'public'::regnamespace and proname = 'create_order_with_details'),
  1,
  'create_order_with_details のオーバーロードは 1 つだけ'
);

-- ---------------------------------------------------------------------------
-- 2. anon は呼べない（1）
-- ---------------------------------------------------------------------------
set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-ANON', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', jsonb_build_array(public.t1214b_detail(1, 1000)), 10::smallint) $$,
  '42501', 'permission denied for function create_order_with_details',
  'anon は RPC を呼べない（EXECUTE 権限が無い）'
);

-- ---------------------------------------------------------------------------
-- 3. 違反は拒否される（41。商品数の上限の 3 件は ORD01、他は 22023。#1237 の検証が 30、商品数の上限が 3、商品マスタとの照合が 8）
--    基準の正しい注文: usage 1・税抜 1000・税込 1100・p_tax_rate 10・明細 600 + 400
--    違反ごとに 1 か所だけ変える
-- ---------------------------------------------------------------------------
reset role;
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014e1","role":"authenticated"}', true);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F01', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', '{}'::jsonb, 10::smallint) $$,
  '22023', '注文の明細が配列ではありません',
  '明細が配列でない（オブジェクト）は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F02', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', null::jsonb, 10::smallint) $$,
  '22023', '注文の明細が配列ではありません',
  '明細が NULLは 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F03', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', '[]'::jsonb, 10::smallint) $$,
  '22023', '注文の明細がありません',
  '明細が空の配列は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F04', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', '[1]'::jsonb, 10::smallint) $$,
  '22023', '注文の明細の要素が JSON オブジェクトではありません',
  '明細の要素が JSON オブジェクトでないは 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F05', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', '[{"subtotal_without_tax": 1000}]'::jsonb, 10::smallint) $$,
  '22023', '明細の数量(count)は 1 以上の整数で指定してください',
  'count が無いは 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F06', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', '[{"count": 0, "subtotal_without_tax": 1000}]'::jsonb, 10::smallint) $$,
  '22023', '明細の数量(count)は 1 以上の整数で指定してください',
  'count が 0は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F07', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', '[{"count": "2", "subtotal_without_tax": 1000}]'::jsonb, 10::smallint) $$,
  '22023', '明細の数量(count)は 1 以上の整数で指定してください',
  'count が文字列は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F08', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', '[{"count": 1.5, "subtotal_without_tax": 1000}]'::jsonb, 10::smallint) $$,
  '22023', '明細の数量(count)は 1 以上の整数で指定してください',
  'count が小数は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F09', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', '[{"count": 1}]'::jsonb, 10::smallint) $$,
  '22023', '明細の税抜小計(subtotal_without_tax)は 0 以上の整数で指定してください',
  'subtotal_without_tax が無いは 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F10', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', '[{"count": 1, "subtotal_without_tax": -1}]'::jsonb, 10::smallint) $$,
  '22023', '明細の税抜小計(subtotal_without_tax)は 0 以上の整数で指定してください',
  'subtotal_without_tax が負数は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F11', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', '[{"count": 1, "subtotal_without_tax": "1000"}]'::jsonb, 10::smallint) $$,
  '22023', '明細の税抜小計(subtotal_without_tax)は 0 以上の整数で指定してください',
  'subtotal_without_tax が文字列は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F12', 'T981', 1::smallint, 1::smallint, '9811', 0, 0, 'クレジットカード', '[{"count": 1, "subtotal_without_tax": 0}]'::jsonb, 10::smallint) $$,
  '22023', '税抜金額は 0 より大きい値で指定してください',
  '税抜金額が 0は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F13', 'T981', 1::smallint, 1::smallint, '9811', null::integer, 1100, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400)), 10::smallint) $$,
  '22023', '税抜金額は 0 より大きい値で指定してください',
  '税抜金額が NULLは 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F14', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 300)), 10::smallint) $$,
  '22023', '明細の税抜小計の合計と税抜金額が一致しません',
  '明細の小計の合計と税抜金額が違うは 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F15', 'T981', 4::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400))) $$,
  '22023', '利用区分(usage)は 1・2・3 のいずれかで指定してください',
  'usage が 1・2・3 以外は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F16', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400)), 8::smallint) $$,
  '22023', '税率が利用区分と一致しません',
  'usage 1（店内）に税率 8 を指定は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F17', 'T981', 2::smallint, 1::smallint, '9811', 1000, 1080, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400)), 10::smallint) $$,
  '22023', '税率が利用区分と一致しません',
  'usage 2（持ち帰り）に税率 10 を指定は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F18', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1099, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400)), 10::smallint) $$,
  '22023', '税込金額が税抜金額と税率から計算した値と一致しません',
  '税額が小さい（税込 1099。10% なら 1100）は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F19', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1101, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400)), 10::smallint) $$,
  '22023', '税込金額が税抜金額と税率から計算した値と一致しません',
  '税額が大きい（税込 1101。10% なら 1100）は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F20', 'T981', 2::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400))) $$,
  '22023', '税込金額が税抜金額と税率から計算した値と一致しません',
  'p_tax_rate が NULL でも期待税率で税額を検査する（usage 2 に税込 1100。8% なら 1080）は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F21', 'T981', 1::smallint, 1::smallint, '9811', 1000, null::integer, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400)), 10::smallint) $$,
  '22023', '税込金額が税抜金額と税率から計算した値と一致しません',
  '税込金額が NULLは 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F22', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'test', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400)), 10::smallint) $$,
  '22023', '支払方法が正しくありません',
  '支払方法が クレジットカード 以外は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F23', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, null::varchar, jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400)), 10::smallint) $$,
  '22023', '支払方法が正しくありません',
  '支払方法が NULLは 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F24', 'T981', 1::smallint, 1::smallint, null::varchar, 1000, 1100, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400)), 10::smallint) $$,
  '22023', '受取番号が指定されていません',
  '受取番号が NULLは 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F25', 'T981', 1::smallint, 1::smallint, '', 1000, 1100, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400)), 10::smallint) $$,
  '22023', '受取番号が指定されていません',
  '受取番号が空文字は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F26', 'T981', 1::smallint, 1::smallint, '   ', 1000, 1100, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400)), 10::smallint) $$,
  '22023', '受取番号が指定されていません',
  '受取番号が空白だけは 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F27', 'T981', 1::smallint, 1::smallint, '9811', 101, 111, 'クレジットカード', (select jsonb_agg(public.t1214b_detail(1, 1)) from generate_series(1, 101)), 10::smallint) $$,
  '22023', '注文の明細が多すぎます（100 件まで）',
  '明細が 101 件（上限 100 件）は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F28', 'T981', 1::smallint, 1::smallint, '9811', 100, 110, 'クレジットカード', jsonb_build_array(jsonb_set(public.t1214b_detail(1, 100), '{count}', '1000000000'::jsonb)), 10::smallint) $$,
  '22023', '明細の数量(count)は 1 以上の整数で指定してください',
  'count が 10 桁（1000000000）は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F29', 'T981', 1::smallint, 1::smallint, '9811', 100, 110, 'クレジットカード', jsonb_build_array(jsonb_set(public.t1214b_detail(1, 100), '{subtotal_without_tax}', '1000000000'::jsonb)), 10::smallint) $$,
  '22023', '明細の税抜小計(subtotal_without_tax)は 0 以上の整数で指定してください',
  'subtotal_without_tax が 10 桁（1000000000）は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-F30', 'T981', 1::smallint, 1::smallint, '9811', 100, 110, 'クレジットカード', jsonb_build_array(jsonb_set(public.t1214b_detail(1, 100), '{subtotal_without_tax}', '1.0'::jsonb)), 10::smallint) $$,
  '22023', '明細の税抜小計(subtotal_without_tax)は 0 以上の整数で指定してください',
  'subtotal_without_tax が 1.0（jsonb は 1.0 のまま保持するため小数扱い）は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-R1', 'T981', 1::smallint, 1::smallint, '9811', 100, 110, 'クレジットカード', jsonb_build_array(public.t1214b_detail(3, 100)), 10::smallint) $$,
  '22023', '明細の税抜小計が商品の価格と一致しません',
  '小計が マスタ価格 × 数量 と違う明細（マスタ 300 × 3 = 900 に対し小計 100）は 22023 で拒否される'
);

-- 商品マスタとの照合（#1248）。金額・税額は注文全体として整合させ、照合の検査に到達させる
select throws_ok(
  $$ select public.create_order_with_details('T1214B-N1', 'T981', 1::smallint, 1::smallint, '9811', 200, 220, 'クレジットカード', jsonb_build_array(public.t1214b_detail(1, 200)), 10::smallint) $$,
  '22023', '明細の税抜小計が商品の価格と一致しません',
  '単価の偽装（マスタ 300 の商品を小計 200 で）は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-N2', 'T981', 1::smallint, 1::smallint, '9811', 300, 330, 'クレジットカード', jsonb_build_array(public.t1214b_detail(1, 0), public.t1214b_detail(1, 300)), 10::smallint) $$,
  '22023', '明細の税抜小計は 0 より大きい値で指定してください',
  '小計 0 の明細（合計は 300 で整合）は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-N3', 'T981', 1::smallint, 1::smallint, '9811', 300, 330, 'クレジットカード',
       jsonb_build_array(jsonb_set(public.t1214b_detail(1, 300), '{size_id}',
         to_jsonb((select size_id from public.sizes where size_name = 'テストサイズ 1214B-none')))), 10::smallint) $$,
  '22023', '商品とサイズの組合せが見つかりません',
  'マスタに無い商品とサイズの組合せは 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-N4', 'T981', 1::smallint, 1::smallint, '9811', 300, 330, 'クレジットカード',
       jsonb_build_array(jsonb_set(public.t1214b_detail(1, 300), '{product_id}', '"1"'::jsonb)), 10::smallint) $$,
  '22023', 'order_details の商品IDとサイズIDは整数で指定してください',
  'product_id が文字列は 22023 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-N5', 'T981', 1::smallint, 1::smallint, '9811', 300, 330, 'クレジットカード',
       jsonb_build_array(public.t1214b_detail(1, 300) - 'size_id'), 10::smallint) $$,
  '22023', 'order_details の商品IDとサイズIDは整数で指定してください',
  'size_id が無い明細は 22023 で拒否される'
);

-- 商品数の上限（#1256）。金額・税額は注文全体として整合させ、点数の検査に到達させる
select throws_ok(
  $$ select public.create_order_with_details('T1214B-C1', 'T981', 1::smallint, 1::smallint, '9811', 3300, 3630, 'クレジットカード', jsonb_build_array(public.t1214b_detail(11, 3300)), 10::smallint) $$,
  'ORD01', 'オーダーは10点まででお願いします。',
  '1 明細で count 11（マスタ 300 × 11 = 3300 で整合）は ORD01 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-C2', 'T981', 1::smallint, 1::smallint, '9811', 11, 12, 'クレジットカード', (select jsonb_agg(public.t1214b_detail(1, 1, 1)) from generate_series(1, 11)), 10::smallint) $$,
  'ORD01', 'オーダーは10点まででお願いします。',
  '明細 11 件で各 count 1（合計 11 点）は ORD01 で拒否される'
);

select throws_ok(
  $$ select public.create_order_with_details('T1214B-C3', 'T981', 1::smallint, 1::smallint, '9811', 999999999, 1099999998, 'クレジットカード', jsonb_build_array(public.t1214b_detail(999999999, 999999999, 1)), 10::smallint) $$,
  'ORD01', 'オーダーは10点まででお願いします。',
  'count 999999999 は、商品数の上限（10 点）で拒否される'
);

-- O1: price × count = 1,500,000,000 × 2 は INTEGER に収まらないが、BIGINT で比較されるので価格の不一致として拒否される（count 2 は点数の上限内）
-- 税抜 999999999・税込 999999999 + floor(999999999 × 10 / 100) = 1099999998（integer に収まる）
select throws_ok(
  $$ select public.create_order_with_details('T1214B-O1', 'T981', 1::smallint, 1::smallint, '9811', 999999999, 1099999998, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 999999999, 1500000000)), 10::smallint) $$,
  '22023', '明細の税抜小計が商品の価格と一致しません',
  '桁あふれ（マスタ 1,500,000,000 × 数量 2 は INTEGER を超える。小計 999999999）は 22023 で拒否される'
);

-- Z1: 価格 0 のマスタ（小計 0）は注文できない。合計は 300 で整合させ、小計 0 の検査に到達させる
select throws_ok(
  $$ select public.create_order_with_details('T1214B-Z1', 'T981', 1::smallint, 1::smallint, '9811', 300, 330, 'クレジットカード', jsonb_build_array(public.t1214b_detail(1, 0, 0), public.t1214b_detail(1, 300)), 10::smallint) $$,
  '22023', '明細の税抜小計は 0 より大きい値で指定してください',
  '価格 0 のマスタの商品（小計 0）は 22023 で拒否される（価格 0 の商品は注文できない）'
);

-- ---------------------------------------------------------------------------
-- 4. 拒否された注文の行は残らない（4）
-- ---------------------------------------------------------------------------
reset role;

select is(
  (select count(*)::int from public.orders),
  (select orders_n from _t1214b_before),
  '検証に失敗した注文は orders に残らない'
);

select is(
  (select count(*)::int from public.orders_detail),
  (select detail_n from _t1214b_before),
  '検証に失敗した注文は orders_detail に残らない'
);

select is(
  (select count(*)::int from public.orders where order_id in ('T1214B-R1', 'T1214B-N1', 'T1214B-N2', 'T1214B-N3', 'T1214B-N4', 'T1214B-N5', 'T1214B-O1', 'T1214B-Z1', 'T1214B-C1', 'T1214B-C2', 'T1214B-C3')),
  0,
  '商品マスタとの照合で拒否された注文（R1・N1〜N5・O1・Z1・C1〜C3）の行は orders に残らない'
);

select is(
  (select count(*)::int from public.orders_detail where order_id in ('T1214B-R1', 'T1214B-N1', 'T1214B-N2', 'T1214B-N3', 'T1214B-N4', 'T1214B-N5', 'T1214B-O1', 'T1214B-Z1', 'T1214B-C1', 'T1214B-C2', 'T1214B-C3')),
  0,
  '商品マスタとの照合で拒否された注文（R1・N1〜N5・O1・Z1・C1〜C3）の行は orders_detail に残らない'
);

-- ---------------------------------------------------------------------------
-- 5. 正常系（lives_ok 9 + is 12）。頻度制限（1 時間に 3 件）のため A〜C は 14e1、D〜F は 14e2、G〜I は 14e3
--    A: 店内・税率 10 を指定 / B: 持ち帰り・税率 8 を指定 / C: ドライブスルー・税率 NULL
--    D: 店内・税率 NULL・端数 / E: 持ち帰り・税率 NULL・端数 / F: 10 件・10 点（上限ちょうど）/ G: 1e2
--    H: クライアントの unit_price_without_tax が 'abc'（無視され、マスタの価格が保存される）
--    I: 同じ (product_id, size_id) が 2 明細に出る（各 count 1・小計 300）
-- ---------------------------------------------------------------------------
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014e1","role":"authenticated"}', true);

select lives_ok(
  $$ select public.create_order_with_details('T1214B-OK-A', 'T981', 1::smallint, 1::smallint, '9811', 1000, 1100, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400, 400)), 10::smallint) $$,
  '店内（usage 1）・p_tax_rate 10の注文を作れる'
);

select lives_ok(
  $$ select public.create_order_with_details('T1214B-OK-B', 'T981', 2::smallint, 1::smallint, '9811', 1000, 1080, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400, 400)), 8::smallint) $$,
  '持ち帰り（usage 2）・p_tax_rate 8の注文を作れる'
);

select lives_ok(
  $$ select public.create_order_with_details('T1214B-OK-C', 'T981', 3::smallint, 1::smallint, '9811', 1000, 1080, 'クレジットカード', jsonb_build_array(public.t1214b_detail(2, 600), public.t1214b_detail(1, 400, 400))) $$,
  'ドライブスルー（usage 3）・p_tax_rate NULL（税率は 8 になる）の注文を作れる'
);

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014e2","role":"authenticated"}', true);

select lives_ok(
  $$ select public.create_order_with_details('T1214B-OK-D', 'T981', 1::smallint, 1::smallint, '9812', 1001, 1101, 'クレジットカード', jsonb_build_array(public.t1214b_detail(1, 1001, 1001))) $$,
  '店内・p_tax_rate NULL・端数あり（1001 × 10% = 100.1 を切り捨て）の注文を作れる'
);

select lives_ok(
  $$ select public.create_order_with_details('T1214B-OK-E', 'T981', 2::smallint, 1::smallint, '9813', 999, 1078, 'クレジットカード', jsonb_build_array(public.t1214b_detail(1, 999, 999))) $$,
  '持ち帰り・p_tax_rate NULL・端数あり（999 × 8% = 79.92 を切り捨て）の注文を作れる'
);

select lives_ok(
  $$ select public.create_order_with_details('T1214B-OK-F', 'T981', 1::smallint, 1::smallint, '9811', 10, 11, 'クレジットカード', (select jsonb_agg(public.t1214b_detail(1, 1, 1)) from generate_series(1, 10)), 10::smallint) $$,
  '明細が 10 件・各 count 1・合計 10 点（商品数の上限ちょうど。各小計 1、合計 10）の注文を作れる'
);

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000014e3","role":"authenticated"}', true);

select lives_ok(
  $$ select public.create_order_with_details('T1214B-OK-G', 'T981', 1::smallint, 1::smallint, '9811', 100, 110, 'クレジットカード', jsonb_build_array(jsonb_set(public.t1214b_detail(1, 1, 100), '{subtotal_without_tax}', '1e2'::jsonb)), 10::smallint) $$,
  'subtotal_without_tax が 1e2（jsonb が 100 に正規化するため整数として扱われる）の注文を作れる'
);

select lives_ok(
  $$ select public.create_order_with_details('T1214B-OK-H', 'T981', 1::smallint, 1::smallint, '9814', 300, 330, 'クレジットカード', jsonb_build_array(jsonb_set(public.t1214b_detail(1, 300), '{unit_price_without_tax}', '"abc"'::jsonb)), 10::smallint) $$,
  'クライアントの unit_price_without_tax が整数でない値（"abc"）でも、無視されて注文を作れる'
);

select lives_ok(
  $$ select public.create_order_with_details('T1214B-OK-I', 'T981', 1::smallint, 1::smallint, '9815', 600, 660, 'クレジットカード', jsonb_build_array(public.t1214b_detail(1, 300), public.t1214b_detail(1, 300)), 10::smallint) $$,
  '同じ (product_id, size_id) が 2 つの明細に出る注文（各 count 1・小計 300）を作れる'
);

reset role;

select is(
  (select tax_rate::text || '/' || price_with_tax::text from public.orders where order_id = 'T1214B-OK-A'),
  '10/1100',
  '店内（usage 1）・p_tax_rate 10: 保存された税率と税込金額が期待どおり'
);

select is(
  (select tax_rate::text || '/' || price_with_tax::text from public.orders where order_id = 'T1214B-OK-B'),
  '8/1080',
  '持ち帰り（usage 2）・p_tax_rate 8: 保存された税率と税込金額が期待どおり'
);

select is(
  (select tax_rate::text || '/' || price_with_tax::text from public.orders where order_id = 'T1214B-OK-C'),
  '8/1080',
  'ドライブスルー（usage 3）・p_tax_rate NULL（税率は 8 になる）: 保存された税率と税込金額が期待どおり'
);

select is(
  (select tax_rate::text || '/' || price_with_tax::text from public.orders where order_id = 'T1214B-OK-D'),
  '10/1101',
  '店内・p_tax_rate NULL・端数あり（1001 × 10% = 100.1 を切り捨て）: 保存された税率と税込金額が期待どおり'
);

select is(
  (select tax_rate::text || '/' || price_with_tax::text from public.orders where order_id = 'T1214B-OK-E'),
  '8/1078',
  '持ち帰り・p_tax_rate NULL・端数あり（999 × 8% = 79.92 を切り捨て）: 保存された税率と税込金額が期待どおり'
);

select is(
  (select count(*)::int from public.orders_detail
    where order_id ~ '^T1214B-OK-[A-E]$'
      and product_name = 'テスト商品 1214B'),
  8,
  '正常な注文の明細が作られている（A〜C は 2 件ずつ、D・E は 1 件ずつ）'
);

select is(
  (select unit_price_without_tax::text from public.orders_detail
    where order_id = 'T1214B-OK-A' and count = 2),
  '300',
  '保存された unit_price_without_tax は商品マスタの価格（300。クライアントは送っていない）'
);

select is(
  (select unit_price_without_tax::text from public.orders_detail where order_id = 'T1214B-OK-H'),
  '300',
  'クライアントが送った unit_price_without_tax（"abc"）は無視され、マスタの価格 300 が保存される'
);

select is(
  (select count(*)::int from public.orders_detail where order_id = 'T1214B-OK-F'),
  10,
  '明細 10 件の注文は、10 行の orders_detail が作られている'
);

select is(
  (select subtotal_without_tax from public.orders_detail where order_id = 'T1214B-OK-G'),
  100,
  '1e2 は整数 100 として保存されている'
);

select is(
  (select count(*)::int from public.orders_detail where order_id = 'T1214B-OK-I'),
  2,
  '同じ (product_id, size_id) の 2 明細は、2 行の orders_detail として保存されている'
);

select is(
  (select count(*)::int from public.orders_detail
    where order_id = 'T1214B-OK-I' and unit_price_without_tax = 300),
  2,
  '同じ (product_id, size_id) の 2 明細は、どちらも単価がマスタの価格 300 で保存されている'
);

-- ---------------------------------------------------------------------------
-- 6. 前提の守り（2）
--    照合の根拠は product_sizes.price。クライアントが価格を書き換えられないことが前提なので、
--    RLS が有効で、書き込み（SELECT 以外）のポリシーが無いことを確かめる。
--    将来、書き込みのポリシーを足すとここで落ちる
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'product_sizes' and cmd <> 'SELECT'),
  0,
  'product_sizes に SELECT 以外のポリシーが無い（価格の書き換えを RLS で防ぐ前提）'
);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.product_sizes'::regclass),
  'product_sizes は RLS が有効（価格の書き換えを RLS で防ぐ前提）'
);

select * from finish();

rollback;
