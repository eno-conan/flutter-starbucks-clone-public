-- ============================================================================
-- Issue #1214 段階 B の採否を決めるための事前検査（本番で実行する）
--   対象: 注文の作成 RPC create_order_with_details に入れる検証ルールが、
--         正規の過去の注文を拒否しないか。あわせて、段階 A
--         （20261102150000_lock_down_orders_writes.sql）の適用前後の権限を確かめる。
--
-- 【これは何か】
--   段階 B の検証ルール（支払方法の種類・明細の小計の合計と税抜金額の一致・税額の計算・
--   usage と税率の組・受取番号の形・明細が 1 件以上・税抜金額が 0 より大きい）を、
--   いまの orders に当てたときに、拒否される行がどれだけあるかを数える。
--   0 件なら、そのルールは入れても過去の注文と矛盾しない。
--
-- 【安全性】
--   SELECT のみ。データを一切変更しない。
--
-- 【実行方法】
--   A. Supabase Dashboard → SQL Editor に貼り付けて実行（推奨）
--      postgres 権限で実行されるため RLS の影響を受けない
--
--   B. CLI から実行する場合（接続文字列は Dashboard の
--      Settings → Database → Connection string）
--        psql "<connection string>" -f supabase_schema/supabase/snippets/preflight_step4.sql
--      ※ 接続文字列はパスワードを含むためシェル履歴に残さないこと
--
-- 【結果の読み方】
--   result = 'OK'   → 問題なし（violations = 0）
--   result = 'WARN' → violations 件の行が、対応するルールで拒否される、
--                     または権限が閉じていない。detail 列に内訳がある
--   result = 'INFO' → 件数や分布を知るための参考値（ルールを決める材料）
--   各行の how_to_read 列に、何が 0 件ならよいかを書いてある。
--
-- 【注意】
--   結果に、注文 ID（例: order_...）が出る。共有するときは、伏せる。
--   No.11〜19（権限の行。11〜18 はテーブル × ロールの 8 行で、11 + row_number() で番号を付けている。
--   19 は保守用の関数 6 つの 1 行。20 以降の行と重ならないよう、テーブル × ロールの行は 8 行以内に保つこと）は、
--   段階 A の適用前は WARN になるのが正しい。適用後に OK になることを確かめる。
--   orders の UPDATE は 20261102140000（#1201 の段階 2）で外れる。段階 2 が未適用の間は
--   権限の行の orders が WARN のままで、detail に UPDATE が出る。
-- ============================================================================

with
-- 注文ごとの明細の件数と小計の合計
detail_sum as (
  select o.order_id,
         o.price_without_tax,
         count(od.id)                           as detail_rows,
         coalesce(sum(od.subtotal_without_tax), 0) as subtotal_total
    from public.orders o
    left join public.orders_detail od on od.order_id = o.order_id
   group by o.order_id, o.price_without_tax
),
-- 税額の計算が合わない注文
tax_mismatch as (
  select usage, tax_rate, count(*) as n
    from public.orders
   where price_with_tax - price_without_tax <> floor(price_without_tax * tax_rate / 100.0)
   group by usage, tax_rate
),
-- 権限の確認用: テーブル × ロール × 権限
priv as (
  select t.name,
         r.role,
         p.priv,
         has_table_privilege(r.role, 'public.' || t.name, p.priv) as held,
         -- orders / orders_detail の SELECT は残す。アーカイブ 2 テーブルは SELECT も閉じる
         (p.priv <> 'SELECT' or t.name like '%archive') as should_be_closed
    from unnest(array['orders', 'orders_detail', 'orders_archive', 'orders_detail_archive']) as t(name)
   cross join unnest(array['anon', 'authenticated']) as r(role)
   cross join unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES']) as p(priv)
),
checks as (

  -- (a) 支払方法の種類と件数
  select 1 as no,
         '(a) payment_method の種類と件数' as check_name,
         count(*) as violations,
         coalesce(string_agg(payment_method || '=' || n, ', ' order by n desc), '(注文なし)') as detail,
         '参考値。ルールで許可する支払方法の一覧を決める材料。想定外の値（test・空文字など）が本番に混ざっていないかを見る。violations は種類の数' as how_to_read,
         'INFO' as severity
    from (select payment_method, count(*) as n from public.orders group by payment_method) s

  -- (b) 明細の小計の合計と price_without_tax が一致しない注文（明細がある注文だけ）
  union all
  select 2,
         '(b) 明細の小計の合計 <> price_without_tax の注文（明細ありのみ）',
         count(*),
         coalesce('例: ' || (array_agg(order_id order by order_id))[1], ''),
         '0 件ならよい。0 件でないと、「小計の合計 = 税抜金額」のルールが過去の注文を拒否する',
         'WARN'
    from detail_sum
   where detail_rows > 0 and subtotal_total <> price_without_tax

  -- (b-2) = (f) 明細が 0 件の注文（orders_detail が無い注文）
  union all
  select 3,
         '(b-2)/(f) 明細が 0 件の注文（orders_detail が無い注文）',
         count(*),
         coalesce('例: ' || (array_agg(order_id order by order_id))[1], ''),
         '0 件ならよい。0 件でないと、「明細が 1 件以上」のルールが過去の注文を拒否する（(b) の対象にも入らない）',
         'WARN'
    from detail_sum
   where detail_rows = 0

  -- (c) 税額が floor(price_without_tax * tax_rate / 100.0) と合わない注文
  union all
  select 4,
         '(c) price_with_tax - price_without_tax <> floor(price_without_tax * tax_rate / 100.0) の注文',
         coalesce(sum(n), 0)::bigint,
         coalesce(string_agg('usage=' || usage || ',tax_rate=' || tax_rate || ':' || n || '件', ' / ' order by usage, tax_rate), ''),
         '0 件ならよい。0 件でないと、「税額 = 切り捨て」のルールが過去の注文を拒否する。detail の内訳（usage・tax_rate）で、端数の処理（切り捨て・四捨五入）が違う注文を特定する',
         'WARN'
    from tax_mismatch

  -- (d) usage と tax_rate の組
  union all
  select 5,
         '(d) usage と tax_rate の組（1→10、2・3→8 以外）',
         coalesce(sum(n) filter (where not ((usage = 1 and tax_rate = 10) or (usage in (2, 3) and tax_rate = 8))), 0)::bigint,
         coalesce(string_agg('usage=' || usage || ',tax_rate=' || tax_rate || ':' || n || '件', ' / ' order by usage, tax_rate), '(注文なし)'),
         '0 件ならよい（violations は 1→10・2/3→8 以外の組の注文数）。0 件でないと、「usage から税率が決まる」ルールが過去の注文を拒否する。detail は全部の組の件数',
         'WARN'
    from (select usage, tax_rate, count(*) as n from public.orders group by usage, tax_rate) s

  -- (e) pickup_number の長さ
  union all
  select 6,
         '(e-1) pickup_number が空文字の注文',
         count(*),
         '',
         '0 件ならよい。0 件でないと、「受取番号は空でない」ルールが過去の注文を拒否する',
         'WARN'
    from public.orders
   where length(pickup_number) = 0

  union all
  select 7,
         '(e-2) pickup_number の最大の長さ',
         coalesce(max(length(pickup_number)), 0),
         '',
         '参考値。ルールで許す桁数の上限を決める材料（列の型は varchar(32)）',
         'INFO'
    from public.orders

  union all
  select 8,
         '(e-3) pickup_number の最小の長さ',
         coalesce(min(length(pickup_number)), 0),
         '',
         '参考値。ルールで許す桁数の下限を決める材料',
         'INFO'
    from public.orders

  -- (g) price_without_tax = 0 の注文
  union all
  select 9,
         '(g) price_without_tax = 0 の注文',
         count(*),
         '',
         '0 件ならよい。0 件でないと、「税抜金額は 0 より大きい」ルールが過去の注文を拒否する（無料の注文があるなら、ルールを変える）',
         'WARN'
    from public.orders
   where price_without_tax = 0

  -- (h) provided_status の分布
  union all
  select 10,
         '(h) orders の provided_status の分布',
         count(*),
         coalesce(string_agg(provided_status::text || '=' || n, ', ' order by provided_status::text), '(注文なし)'),
         '参考値。pending 以外（preparing・provided・cancelled）が混ざっていても、過去の注文なので正しい。violations は状態の種類の数',
         'INFO'
    from (select provided_status, count(*) as n from public.orders group by provided_status) s

  -- (i) 権限の確認（段階 A の適用後は、すべて OK になる）
  union all
  select 11 + row_number() over (order by s.name, s.role),
         '(i) 権限: ' || s.name || ' / ' || s.role,
         s.closed_but_held,
         '付いている権限: ' || coalesce(s.held_privs, '(なし)'),
         case when s.name like '%archive'
              then '0 件ならよい。アーカイブのテーブルは service_role だけが使う。付いている権限があれば閉じていない'
              else '0 件ならよい。付いている権限は SELECT だけが正しい。それ以外があれば閉じていない（orders の UPDATE は 20261102140000 で外れる）'
         end,
         'WARN'
    from (
      select name, role,
             count(*) filter (where held and should_be_closed) as closed_but_held,
             string_agg(priv, ', ' order by priv) filter (where held) as held_privs
        from priv
       group by name, role
    ) s

  -- (i-1) 保守用の関数（cron から呼ぶ 6 つ）の EXECUTE。番号 19 は権限の行の最後（11〜18 は上の行）
  union all
  select 19,
         '(i) 権限: 保守用の関数 6 つを anon / authenticated が実行できる',
         count(*),
         coalesce(string_agg(f.sig || ' / ' || r.role, ', ' order by f.sig, r.role), ''),
         '0 件ならよい（violations は、実行できる 関数 × ロール の数）。archive_old_orders(0) は orders を全部アーカイブへ移して消すので、anon / authenticated が実行できてはならない（段階 A の適用前は WARN）',
         'WARN'
    from unnest(array[
           'public.archive_old_orders(integer)',
           'public.archive_old_star_usage(integer)',
           'public.cleanup_expired_user_tickets(integer)',
           'public.cleanup_abandoned_carts(integer)',
           'public.cleanup_expired_pre_signup_users(integer)',
           'public.cleanup_email_check_rate_limits(integer)'
         ]) as f(sig)
   cross join unnest(array['anon', 'authenticated']) as r(role)
   where has_function_privilege(r.role, f.sig, 'EXECUTE')

  -- (i-2) 列単位の権限（テーブル単位とは別に付く）
  union all
  select 20,
         '(i) 権限: 列単位の GRANT（anon / authenticated）',
         count(*),
         coalesce(string_agg(c.relname || '.' || a.attname, ', ' order by c.relname, a.attname), ''),
         '0 件ならよい。列単位で付いた権限は、テーブルへの REVOKE で外れる。残っていれば、別の grantor が付けた可能性がある',
         'WARN'
    from pg_attribute a
    join pg_class c on c.oid = a.attrelid
    join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
    cross join lateral aclexplode(a.attacl) as acl
   where c.relname in ('orders', 'orders_detail', 'orders_archive', 'orders_detail_archive')
     and a.attacl is not null
     and acl.grantee in (select oid from pg_roles where rolname in ('anon', 'authenticated'))

  -- (i-3) create_order_with_details の EXECUTE
  union all
  select 21,
         '(i) 権限: create_order_with_details を anon / PUBLIC が実行できる',
         (select count(*)::bigint from pg_roles r
           where r.rolname = 'anon'
             and has_function_privilege(r.rolname, p.oid, 'EXECUTE')),
         '引数: ' || pg_get_function_identity_arguments(p.oid),
         '0 件ならよい。anon に EXECUTE があれば閉じていない（段階 A の適用前は WARN）',
         'WARN'
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname = 'create_order_with_details'

  -- (j) RLS の有効と、ポリシーの一覧
  union all
  select 22,
         '(j) RLS が無効のテーブル（orders・orders_detail・orders_archive・orders_detail_archive）',
         count(*) filter (where not c.relrowsecurity),
         string_agg(c.relname || '=' || case when c.relrowsecurity then 'on' else 'off' end, ', ' order by c.relname),
         '0 件ならよい。4 テーブルとも RLS が有効であること',
         'WARN'
    from pg_class c
   where c.oid in ('public.orders'::regclass, 'public.orders_detail'::regclass,
                   'public.orders_archive'::regclass, 'public.orders_detail_archive'::regclass)

  union all
  select 23,
         '(j) 書き込み系のポリシー（orders・orders_detail・アーカイブ 2 テーブル。INSERT / UPDATE / DELETE / ALL）',
         count(*),
         coalesce(string_agg(tablename || '.' || policyname || '(' || cmd || ')', ', ' order by tablename, policyname), ''),
         '0 件ならよい。INSERT のポリシー insert_own_orders は段階 A で外れる。UPDATE のポリシー update_own_or_store_orders は 20261102140000 で外れる',
         'WARN'
    from pg_policies
   where schemaname = 'public'
     and tablename in ('orders', 'orders_detail', 'orders_archive', 'orders_detail_archive')
     and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')

  union all
  select 24,
         '(j) ポリシーの一覧（orders・orders_detail・アーカイブ 2 テーブル）',
         count(*),
         coalesce(string_agg(tablename || '.' || policyname || '(' || cmd || ', ' || array_to_string(roles, '|') || ')',
                             ', ' order by tablename, policyname), '(ポリシーなし)'),
         '参考値。orders は SELECT のポリシーが残る。orders_detail は SELECT だけ。アーカイブ 2 テーブルはポリシー無し（service_role だけが使う）',
         'INFO'
    from pg_policies
   where schemaname = 'public'
     and tablename in ('orders', 'orders_detail', 'orders_archive', 'orders_detail_archive')

)
select
  case when severity = 'INFO' then 'INFO'
       when violations = 0 then 'OK'
       else severity end as result,
  no,
  check_name,
  violations,
  detail,
  how_to_read
from checks
order by
  (severity <> 'INFO' and violations > 0) desc,
  no;
