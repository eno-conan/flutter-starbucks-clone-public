-- Issue #1251: 商品マスタ系の 6 テーブルから、anon / authenticated の書き込み権限を取り消す
--
-- ###########################################################################
-- # 適用の前提（必ず確認する）
-- #   本番の実際の権限を、読み取りで確認する（Dashboard の SQL Editor）。
-- #     select table_name, grantee, privilege_type
-- #       from information_schema.role_table_grants
-- #      where table_schema = 'public'
-- #        and table_name in ('categories', 'product_sizes', 'product_temperature_types',
-- #                           'products', 'sizes', 'temperature_types')
-- #        and grantee in ('anon', 'authenticated', 'PUBLIC')
-- #        and privilege_type <> 'SELECT'
-- #      order by 1, 2, 3;
-- #   行が返れば、このマイグレーションが外す対象。返らなければ、すでに外れている（再適用しても害は無い）。
-- #   列単位の権限は、末尾の DO ブロックが検査する。テーブルの所有者が postgres 以外で REVOKE が効かない場合も、
-- #   DO ブロックが例外で適用を止める。
-- #   アプリ・Edge Function・スクリプトが、この 6 テーブルに anon / authenticated の権限で
-- #   書き込んでいないことは、リポジトリの検索で確認済み（下の「アプリの正規経路への影響」）。
-- ###########################################################################
--
-- 変更前の問題:
--   categories・product_sizes・product_temperature_types・products・sizes・temperature_types の 6 テーブルには、
--   作成時（20250301223459_create_product_and_related_table.sql）に、anon / authenticated へ
--   DELETE・INSERT・REFERENCES・SELECT・TRIGGER・TRUNCATE・UPDATE の権限が付いたままになっている。
--   後から取り消すマイグレーションは無い（全マイグレーションを検索して確認）。
--   書き込みを防いでいたのは RLS だけ（20250306123103_set_rls_select_true_to_public_table.sql: RLS を有効にして、
--   SELECT のポリシーだけを作っている）。ポリシーが無い書き込みは RLS が拒否するが、
--   将来、書き込みのポリシーが 1 つ足されると、価格・商品名が書き換えられる。
--   TRUNCATE は RLS の対象外で、PostgREST が公開しないという前提に頼っていた。
--   #1248（20261105100000）で、product_sizes.price が、注文の金額の根拠になった。
--   価格を書き換えられれば、注文の金額を自由にできるため、権限の層でも閉じる。
--
-- このマイグレーション:
--   1. 6 テーブルから、INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES を PUBLIC・anon・authenticated から外す。
--      SELECT は外さない（アプリが商品を読む。RLS のポリシー read_only_* は TO public の SELECT）。
--      service_role と所有者の権限は変えない。
--   2. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--      anon・authenticated の書き込み系の権限（テーブル単位・列単位）が残っていないこと、SELECT が残っていること、
--      service_role の権限が残っていること、RLS が有効なこと、SELECT 以外のポリシーが無いこと。
--   テーブルへの REVOKE は、同じ種類の列単位の権限も各列から外す。
--
-- アプリの正規経路への影響: なし。
--   - アプリ（lib/・server/）、Edge Function、supabase_schema/scripts/、functions/ に、この 6 テーブルへの
--     書き込み（insert / update / delete / upsert）は無い（リポジトリの検索で確認）。商品は RPC
--     get_products_with_sizes_and_categories などで読む（SELECT の権限は残る）。
--   - マイグレーションと seed.sql は、所有者（postgres）の権限で実行されるので影響しない。
--     マスタの追加・改定は、Dashboard（所有者）か service_role で行う。
--   - 実行時にこの 6 テーブルへ書き込む関数・トリガーは無い（マイグレーションの検索で確認）。
--     書き込みは、適用時に 1 回だけ流れる 20250302082515_insert_data_related_product_tables.sql（初期データ）と
--     20260820100001_step3_amount_and_lifecycle_constraints.sql（created_at / updated_at の NULL 埋め）だけ。
--   - 手動実行の supabase_schema/products_images_svg/update_product_images.sql（UPDATE products）は、
--     Dashboard（所有者）か service_role で実行する。anon / authenticated の接続からは実行できなくなる。
-- 既存行への影響: なし（権限の変更のみ。データは変えない）。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（そのままコピーして使える）。
--   **この戻し方は、マスタの価格・商品名を、権限の層では守れない状態へ戻る。戻す前に、理由を Issue に残す。**
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
--     ON TABLE public.categories, public.product_sizes, public.product_temperature_types,
--              public.products, public.sizes, public.temperature_types
--     TO anon, authenticated;
-- 再実行: REVOKE は冪等。COMMENT ON TABLE は変えない（定義書の自動生成に影響するため）。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. 書き込み系の権限を外す（SELECT は残す。service_role と所有者の権限も残る）
-- ---------------------------------------------------------------------------
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
  ON TABLE public.categories,
           public.product_sizes,
           public.product_temperature_types,
           public.products,
           public.sizes,
           public.temperature_types
  FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. 検証（違えば例外にして、適用を止める）
-- ---------------------------------------------------------------------------
DO $do$
DECLARE
  v_tbl   text;
  v_role  text;
  v_priv  text;
  v_col   text;
BEGIN
  FOREACH v_tbl IN ARRAY ARRAY[
    'categories', 'product_sizes', 'product_temperature_types', 'products', 'sizes', 'temperature_types'
  ] LOOP

    -- anon・authenticated: 書き込み系の権限（テーブル単位）が無く、SELECT はある
    FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES'] LOOP
        IF has_table_privilege(v_role, format('public.%I', v_tbl), v_priv) THEN
          RAISE EXCEPTION '%: % にテーブルの % 権限が残っています', v_tbl, v_role, v_priv;
        END IF;
      END LOOP;

      IF NOT has_table_privilege(v_role, format('public.%I', v_tbl), 'SELECT') THEN
        RAISE EXCEPTION '%: % の SELECT 権限がありません（アプリが商品を読めなくなります）', v_tbl, v_role;
      END IF;

      -- 列単位（has_column_privilege はテーブル単位の権限も含めて判定する）
      FOR v_col IN
        SELECT a.attname FROM pg_attribute a
         WHERE a.attrelid = format('public.%I', v_tbl)::regclass AND a.attnum > 0 AND NOT a.attisdropped
      LOOP
        FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'REFERENCES'] LOOP
          IF has_column_privilege(v_role, format('public.%I', v_tbl), v_col, v_priv) THEN
            RAISE EXCEPTION '%: % に列 % の % 権限が残っています', v_tbl, v_role, v_col, v_priv;
          END IF;
        END LOOP;
      END LOOP;
    END LOOP;

    -- service_role: 管理用の権限は変えていない
    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] LOOP
      IF NOT has_table_privilege('service_role', format('public.%I', v_tbl), v_priv) THEN
        RAISE EXCEPTION '%: service_role の % 権限がありません', v_tbl, v_priv;
      END IF;
    END LOOP;

    -- RLS は有効のまま。SELECT 以外のポリシーは無い
    IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = format('public.%I', v_tbl)::regclass) THEN
      RAISE EXCEPTION '%: RLS が無効です', v_tbl;
    END IF;

    IF EXISTS (
      SELECT 1 FROM pg_policies p
       WHERE p.schemaname = 'public' AND p.tablename = v_tbl AND p.cmd <> 'SELECT'
    ) THEN
      RAISE EXCEPTION '%: SELECT 以外のポリシーがあります', v_tbl;
    END IF;
  END LOOP;
END
$do$;
