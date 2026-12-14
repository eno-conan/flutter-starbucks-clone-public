-- ============================================================================
-- Issue #1248 の事前検査（適用前に本番で実行する）
--   対象: 注文の作成 RPC create_order_with_details が、明細の小計を商品マスタ
--         （product_sizes.price）と照合する検証（20261105100000）を入れても、
--         いまのカートと価格表が拒否されないか。
--
-- 【安全性】
--   SELECT のみ。データを一切変更しない。
--
-- 【実行方法】
--   Supabase Dashboard → SQL Editor に貼り付けて実行（推奨。postgres 権限で RLS の影響を受けない）
--   または psql "<connection string>" -f supabase_schema/supabase/snippets/preflight_order_prices.sql
--   ※ 接続文字列はパスワードを含むためシェル履歴に残さないこと
--
-- 【結果の読み方】
--   result = 'OK'   → 問題なし（violations = 0）
--   result = 'WARN' → violations 件が、新しい検証と矛盾する。detail 列に内訳がある
--   result = 'INFO' → 件数を知るための参考値
--   各行の how_to_read 列に、何が 0 件ならよいかを書いてある。
--
-- 【注意】
--   結果に、商品ID・サイズIDが出る（ユーザーIDは出さない）。
-- ============================================================================

with
-- マスタと突き合わせたカート明細
cart_check as (
  select cd.product_id,
         cd.size_id,
         cd.subtotal_without_tax,
         cd.count,
         ps.price,
         (ps.product_id is null) as no_master,
         (ps.product_id is not null
          and cd.subtotal_without_tax::bigint <> ps.price::bigint * cd.count::bigint) as price_mismatch
    from public.carts_detail cd
    left join public.product_sizes ps
      on ps.product_id = cd.product_id and ps.size_id = cd.size_id
),
-- 今のマスタの価格と単価が違う過去の注文明細
od_mismatch as (
  select od.order_id, o.created_at
    from public.orders_detail od
    join public.product_sizes ps
      on ps.product_id = od.product_id and ps.size_id = od.size_id
    join public.orders o on o.order_id = od.order_id
   where od.unit_price_without_tax <> ps.price
),
checks as (

  -- (a) 今のカートで注文すると拒否される明細
  select 1 as no,
         '(a) carts_detail のうち、マスタに無い組、または 小計 <> price × count の明細' as check_name,
         count(*) as violations,
         coalesce('マスタに無い=' || count(*) filter (where no_master)
                  || ', 価格が合わない=' || count(*) filter (where price_mismatch), '') as detail,
         '0 件ならよい。0 件でないと、そのカートで注文すると新しい検証で拒否される（価格改定の前に入れた古い小計など）' as how_to_read,
         'WARN' as severity
    from cart_check
   where no_master or price_mismatch

  -- (b) 過去の注文の単価が今のマスタと違う（価格改定があったか）
  union all
  select 2,
         '(b) orders_detail の unit_price_without_tax が今の product_sizes.price と違う明細',
         count(*),
         coalesce('最新の注文日: ' || max(created_at)::date::text, '(なし)'),
         '参考値。件数があれば、過去に価格改定があった。最新の日付が近いほど、古い小計のカートが残る可能性が高い',
         'INFO'
    from od_mismatch

  -- (c) 価格 0 のマスタ
  union all
  select 3,
         '(c) product_sizes.price = 0 の行',
         count(*),
         coalesce('例: product_id=' || (array_agg(product_id order by product_id, size_id))[1]
                  || ', size_id=' || (array_agg(size_id order by product_id, size_id))[1], ''),
         '0 件ならよい。0 件でないと、その商品は小計 0 になり、「小計は 0 より大きい」の拒否と矛盾して注文できない',
         'WARN'
    from public.product_sizes
   where price = 0

  -- (d) 小計 0 の過去の注文明細
  union all
  select 4,
         '(d) subtotal_without_tax = 0 の過去の orders_detail',
         count(*),
         '',
         '参考値。過去に小計 0 の明細があっても、過去の行は書き換えない。今後は拒否される',
         'INFO'
    from public.orders_detail
   where subtotal_without_tax = 0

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
