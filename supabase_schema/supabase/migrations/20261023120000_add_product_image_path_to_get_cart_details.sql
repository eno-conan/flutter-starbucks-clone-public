-- Issue #1059: モバイルオーダー概要画面（カート）の商品画像が旧画像のままだった。
--
-- 変更前の問題
--   get_cart_details が商品画像のパスを返さず、アプリ側（TileProductInfo）が固定のサンプル画像を
--   表示していた。商品一覧・商品選択は products.product_image_path から Storage の公開 URL を作って
--   いるため、概要画面だけ #606 の画像刷新が反映されなかった。
--
-- 変更内容
--   戻り値に product_image_path (text) を追加する。返却するのは products の公開カラム 1 つだけで、
--   既存の search_path 固定（20260221140000）と SECURITY DEFINER はそのまま維持する。
--
-- アプリ側の正規経路に影響しない理由
--   既存カラムの名前・型・順序は変えず末尾に追加するだけ。CartDetail.fromJson は
--   product_image_path を nullable として読むので、このマイグレーション適用前の旧アプリ・
--   適用前のサーバーのどちらの組み合わせでも動く（未適用時は従来のプレースホルダー表示）。
--
-- 既存行への影響
--   なし（関数の再作成のみ。テーブルのデータは変更しない）。
--   戻り値の型を変えるため CREATE OR REPLACE ではなく DROP してから作り直す。

DROP FUNCTION IF EXISTS public.get_cart_details(uuid);

CREATE OR REPLACE FUNCTION public.get_cart_details(input_user_id uuid)
 RETURNS TABLE(
   item_index integer, product_id integer, product_name text,
   temperature_type_id integer, type_name text, size_id integer,
   size_name text, count integer, subtotal_without_tax integer,
   product_image_path text
 )
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY
  SELECT
    cd.item_index, cd.product_id, p.product_name,
    cd.temperature_type_id, tt.type_name, cd.size_id,
    s.size_name, cd.count, cd.subtotal_without_tax,
    p.product_image_path::text
  FROM carts_detail cd
  INNER JOIN products p ON cd.product_id = p.product_id
  INNER JOIN temperature_types tt ON cd.temperature_type_id = tt.temperature_type_id
  INNER JOIN sizes s ON cd.size_id = s.size_id
  WHERE cd.user_id = input_user_id
  ORDER BY cd.item_index;
END;
$function$;
