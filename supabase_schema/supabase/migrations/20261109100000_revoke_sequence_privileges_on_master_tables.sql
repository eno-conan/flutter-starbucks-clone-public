-- Issue #1277（#1258 の続き。PR A: マスタ系 4 個）: マスタ系のシーケンスから、anon / authenticated の権限を取り消す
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
-- #        and c.relname in ('prefectures_id_seq', 'campaign_settings_id_seq',
-- #                          'e_tickets_promotions_id_seq', 'e_tickets_special_offers_id_seq');
-- #   true が返れば、このマイグレーションが外す対象（2026-11-08 の本番は、13 個すべてで true だった）。
-- #   すべて false なら、すでに外れている（再適用しても害は無い）。
-- #   シーケンスの所有者が postgres 以外で REVOKE が効かない場合は、末尾の DO ブロックが例外で適用を止める。
-- ###########################################################################
--
-- 変更前の問題:
--   prefectures・campaign_settings・e_tickets_promotions・e_tickets_special_offers の ID 用シーケンス 4 つには、
--   anon / authenticated に USAGE・SELECT・UPDATE の権限が付いている。
--   リポジトリのマイグレーションに、シーケンスへの GRANT は無い。権限の出どころは、Supabase の既定の権限
--   （ALTER DEFAULT PRIVILEGES。リポジトリの外）で、postgres が public に作ったシーケンスに自動で付く。
--   PostgREST は nextval / setval を公開しないので、実害は低い評価。ただし、権限の層では閉じていない。
--   nextval で ID の欠番を作れ、UPDATE 権限があれば setval でシーケンスの値を動かせる。
--   商品マスタ系の 4 つは #1258（20261108100000）で取り消し済み。
--
-- このマイグレーション:
--   1. 4 つのシーケンスから、USAGE・SELECT・UPDATE を PUBLIC・anon・authenticated から外す。
--      service_role と所有者の権限は変えない。
--   2. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--
-- アプリの正規経路への影響: なし。
--   - 4 テーブルへの書き込みは、マイグレーション・seed・Dashboard（所有者）と service_role だけ。
--     anon / authenticated が直接 INSERT する経路は無い（INSERT のポリシーも無い。lib/・server/・
--     supabase_schema/supabase/functions/ の検索と、マイグレーションの検索で確認）。
--   - 4 テーブルの読み取り（SELECT）は、テーブルの権限と RLS で動き、シーケンスを使わない。
--   - 将来、ユーザーが行を追加する機能が要るときは、RPC（SECURITY DEFINER）を通す。
--     RPC は所有者の権限で動くので、シーケンスの権限は要らない。
-- 既存行への影響: なし（権限の変更のみ。データは変えない）。
--
-- 対象外（別に扱う）:
--   - ユーザー由来の 5 個（stores・store_profiles・user_tickets・staff_schedules・star_rewards_exchange_items の
--     各 id_seq）は、PR B で扱う（#1277）。
--   - 今後作るシーケンスに権限が自動で付く仕組み（既定の権限）は変えない。#1239 の候補 4 と同じ論点。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（そのままコピーして使える）。
--   **この戻し方は、シーケンスを権限の層では守れない状態へ戻る。戻す前に、理由を Issue に残す。**
--   GRANT USAGE, SELECT, UPDATE
--     ON SEQUENCE public.prefectures_id_seq,
--                 public.campaign_settings_id_seq,
--                 public.e_tickets_promotions_id_seq,
--                 public.e_tickets_special_offers_id_seq
--     TO anon, authenticated;
-- 再実行: REVOKE は冪等。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. 権限を外す（service_role と所有者の権限は残る）
-- ---------------------------------------------------------------------------
REVOKE USAGE, SELECT, UPDATE
  ON SEQUENCE public.prefectures_id_seq,
              public.campaign_settings_id_seq,
              public.e_tickets_promotions_id_seq,
              public.e_tickets_special_offers_id_seq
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
    'prefectures_id_seq', 'campaign_settings_id_seq',
    'e_tickets_promotions_id_seq', 'e_tickets_special_offers_id_seq'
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
