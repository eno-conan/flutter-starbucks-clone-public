-- Issue #1258: 商品マスタ系のシーケンスから、anon / authenticated の権限を取り消す
--
-- ###########################################################################
-- # 適用の前提（必ず確認する）
-- #   本番の実際の権限を、読み取りで確認する（Dashboard の SQL Editor）。
-- #     select c.relname as sequence,
-- #            has_sequence_privilege('anon', c.oid, 'USAGE') as anon_usage,
-- #            has_sequence_privilege('authenticated', c.oid, 'USAGE') as auth_usage,
-- #            has_sequence_privilege('authenticated', c.oid, 'UPDATE') as auth_update
-- #       from pg_class c join pg_namespace n on n.oid = c.relnamespace
-- #      where n.nspname = 'public' and c.relkind = 'S'
-- #        and c.relname in ('categories_category_id_seq', 'products_product_id_seq',
-- #                          'sizes_size_id_seq', 'temperature_types_temperature_type_id_seq');
-- #   true が返れば、このマイグレーションが外す対象（2026-11-08 の本番は、13 個すべてで true だった）。
-- #   すべて false なら、すでに外れている（再適用しても害は無い）。
-- #   シーケンスの所有者が postgres 以外で REVOKE が効かない場合は、末尾の DO ブロックが例外で適用を止める。
-- ###########################################################################
--
-- 変更前の問題:
--   商品マスタ系のテーブルのシーケンス 4 つ
--   （categories_category_id_seq・products_product_id_seq・sizes_size_id_seq・temperature_types_temperature_type_id_seq）には、
--   anon / authenticated に USAGE・SELECT・UPDATE の権限が付いている。
--   リポジトリのマイグレーションに、シーケンスへの GRANT は 1 件も無い。権限の出どころは、Supabase の既定の権限
--   （ALTER DEFAULT PRIVILEGES。リポジトリの外）で、postgres が public に作ったシーケンスに自動で付く。
--   テーブルの書き込み権限は #1251（20261105110000）で取り消したが、シーケンスの権限は対象外だった。
--   PostgREST は nextval / setval を公開しないので、実害は低い評価。ただし、権限の層では閉じていない。
--   nextval で ID の欠番を作れ、UPDATE 権限があれば setval でシーケンスの値を動かせる。
--
-- このマイグレーション:
--   1. 4 つのシーケンスから、USAGE・SELECT・UPDATE を PUBLIC・anon・authenticated から外す。
--      service_role と所有者の権限は変えない。
--   2. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--
-- アプリの正規経路への影響: なし。
--   - 4 つのシーケンスは、各テーブルの serial の ID 列の既定値（nextval）だけが使う。
--     その列に INSERT するのは、マイグレーション・seed・Dashboard（所有者）と service_role だけで、
--     anon / authenticated が直接 INSERT する経路は無い（#1251 で、テーブルの INSERT 権限も外してある）。
--   - アプリ・Edge Function は、これらのシーケンスを直接使わない（lib/・supabase_schema/supabase/functions/ の検索で確認）。
-- 既存行への影響: なし（権限の変更のみ。データは変えない）。
--
-- 対象外（別に扱う）:
--   - 残りの 9 個（prefectures・stores・store_profiles・campaign_settings・e_tickets_promotions・
--     e_tickets_special_offers・user_tickets・staff_schedules・star_rewards_exchange_items の各 id_seq）にも、
--     同じ権限が付いている（2026-11-08 の本番で確認）。アプリが直接書き込む経路は見つかっていないが、
--     この Issue の範囲（商品マスタ系）を超えるため、棚卸しの結果として設計書 0010 に記録し、扱いは別に決める。
--   - 今後作るシーケンスに権限が自動で付く仕組み（既定の権限）は変えない。#1239 の候補 4 と同じ論点。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（そのままコピーして使える）。
--   **この戻し方は、シーケンスを権限の層では守れない状態へ戻る。戻す前に、理由を Issue に残す。**
--   GRANT USAGE, SELECT, UPDATE
--     ON SEQUENCE public.categories_category_id_seq,
--                 public.products_product_id_seq,
--                 public.sizes_size_id_seq,
--                 public.temperature_types_temperature_type_id_seq
--     TO anon, authenticated;
-- 再実行: REVOKE は冪等。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. 権限を外す（service_role と所有者の権限は残る）
-- ---------------------------------------------------------------------------
REVOKE USAGE, SELECT, UPDATE
  ON SEQUENCE public.categories_category_id_seq,
              public.products_product_id_seq,
              public.sizes_size_id_seq,
              public.temperature_types_temperature_type_id_seq
  FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. 検証（違えば例外にして、適用を止める）
-- ---------------------------------------------------------------------------
DO $do$
DECLARE
  v_seq   text;
  v_role  text;
  v_priv  text;
BEGIN
  FOREACH v_seq IN ARRAY ARRAY[
    'categories_category_id_seq', 'products_product_id_seq',
    'sizes_size_id_seq', 'temperature_types_temperature_type_id_seq'
  ] LOOP
    FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
      FOREACH v_priv IN ARRAY ARRAY['USAGE', 'SELECT', 'UPDATE'] LOOP
        IF has_sequence_privilege(v_role, format('public.%I', v_seq), v_priv) THEN
          RAISE EXCEPTION '%: % に % 権限が残っています', v_seq, v_role, v_priv;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;
END
$do$;
