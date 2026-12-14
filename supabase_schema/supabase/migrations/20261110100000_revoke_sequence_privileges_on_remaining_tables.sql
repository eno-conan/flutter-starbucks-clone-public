-- Issue #1277（#1258・PR A の続き。PR B: 残りの 5 個）: 残りのシーケンスから、anon / authenticated の権限を取り消す
--
-- ###########################################################################
-- # 適用の前提（必ず確認する）
-- #   本番の実際の権限を、読み取りで確認する（Dashboard の SQL Editor）。SELECT も含める。
-- #     select c.relname as sequence,
-- #            r.rolname as role,
-- #            has_sequence_privilege(r.rolname, c.oid, 'USAGE')  as usage_priv,
-- #            has_sequence_privilege(r.rolname, c.oid, 'SELECT') as select_priv,
-- #            has_sequence_privilege(r.rolname, c.oid, 'UPDATE') as update_priv,
-- #            pg_get_userbyid(c.relowner) as owner
-- #       from pg_class c
-- #       join pg_namespace n on n.oid = c.relnamespace
-- #      cross join (select rolname from pg_roles where rolname in ('anon', 'authenticated', 'service_role')) r
-- #      where n.nspname = 'public' and c.relkind = 'S'
-- #        and c.relname in ('stores_id_seq', 'store_profiles_id_seq', 'user_tickets_id_seq',
-- #                          'staff_schedules_id_seq', 'star_rewards_exchange_items_id_seq')
-- #      order by 1, 2;
-- #   anon・authenticated の行が true なら、このマイグレーションが外す対象（2026-11-08 の本番は、13 個すべてで
-- #   USAGE と UPDATE が true だった）。service_role の行は、適用後も true のまま残る。
-- #   anon・authenticated がすべて false なら、すでに外れている（再適用しても害は無い）。
-- #   シーケンスの所有者が postgres 以外で REVOKE が効かない場合は、末尾の DO ブロックが例外で適用を止める。
-- #
-- #   （任意）上の 3 ロール以外（supabase_auth_admin など）への付与も含めて、付与先を全件見る。
-- #     select c.relname as sequence, a.grantee::regrole as grantee, a.privilege_type
-- #       from pg_class c
-- #       join pg_namespace n on n.oid = c.relnamespace
-- #      cross join lateral aclexplode(c.relacl) a
-- #      where n.nspname = 'public' and c.relkind = 'S'
-- #        and c.relname in ('stores_id_seq', 'store_profiles_id_seq', 'user_tickets_id_seq',
-- #                          'staff_schedules_id_seq', 'star_rewards_exchange_items_id_seq')
-- #      order by 1, 2, 3;
-- #   grantee が「-」の行は PUBLIC への付与。適用後は、anon・authenticated・PUBLIC の行が無いのが期待値。
-- ###########################################################################
--
-- 変更前の問題:
--   stores・store_profiles・user_tickets・staff_schedules・star_rewards_exchange_items の ID 用シーケンス 5 つには、
--   anon / authenticated に USAGE・SELECT・UPDATE の権限が付いている。
--   リポジトリのマイグレーションに、シーケンスへの GRANT は無い。権限の出どころは、Supabase の既定の権限
--   （ALTER DEFAULT PRIVILEGES。リポジトリの外）で、postgres が public に作ったシーケンスに自動で付く。
--   PostgREST は nextval / setval を公開しないので、実害は低い評価。ただし、権限の層では閉じていない。
--   nextval で ID の欠番を作れ、UPDATE 権限があれば setval でシーケンスの値を動かせる。
--   商品マスタ系の 4 つは #1258（20261108100000）、マスタ系の 4 つは PR A（20261109100000）で取り消し済み。
--   このマイグレーションで、public の 13 個すべてが揃う。
--
-- このマイグレーション:
--   1. 5 つのシーケンスから、USAGE・SELECT・UPDATE を PUBLIC・anon・authenticated から外す。
--      service_role と所有者の権限は変えない。
--   2. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--
-- アプリの正規経路への影響: なし。
--   - 5 テーブルへの INSERT は、アプリ（lib/・server/）にも、Edge Function（createStoreAccount の
--     store_profiles だけ。service_role の鍵で動く）にも、RPC・トリガーにも、マイグレーション・seed
--     （所有者の権限で動く）以外には無い。
--   - 5 テーブルの読み取り（SELECT）は、テーブルの権限と RLS で動き、シーケンスを使わない。
--   - スターの交換（star_reward_exchange 画面）は、RPC use_star_points（SECURITY DEFINER）を呼ぶ。
--     この RPC は star_usage に INSERT するだけで、user_tickets には書かない。
--   - 将来、ユーザーが行を追加する機能が要るときは、RPC（SECURITY DEFINER）を通す。
--     RPC は所有者の権限で動くので、シーケンスの権限は要らない。
-- 既存行への影響: なし（権限の変更のみ。データは変えない）。
--
-- user_tickets について（このマイグレーションでは直さない。別に扱う）:
--   user_tickets には、本人の行の INSERT を許すポリシー insert_own_eticket と、anon / authenticated の
--   テーブルの INSERT 権限が、作成時（20260105040224）から残っている。アプリはこの経路を使っていない。
--   このマイグレーションで、id を指定しない REST の INSERT（既定値の nextval を使う）は、
--   permission denied for sequence になる。ただし、id を指定した INSERT は、シーケンスを使わないので通る。
--   つまり、シーケンスの権限を外すだけでは、この経路は閉じない。テーブルの権限とポリシーの扱いは、別 Issue で決める。
--
-- 対象外（別に扱う）:
--   - 今後作るシーケンスに権限が自動で付く仕組み（既定の権限）は変えない。#1239 の候補 4 と同じ論点。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（そのままコピーして使える）。
--   **この戻し方は、シーケンスを権限の層では守れない状態へ戻る。戻す前に、理由を Issue に残す。**
--   GRANT USAGE, SELECT, UPDATE
--     ON SEQUENCE public.stores_id_seq,
--                 public.store_profiles_id_seq,
--                 public.user_tickets_id_seq,
--                 public.staff_schedules_id_seq,
--                 public.star_rewards_exchange_items_id_seq
--     TO anon, authenticated;
-- 再実行: REVOKE は冪等。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. 権限を外す（service_role と所有者の権限は残る）
-- ---------------------------------------------------------------------------
REVOKE USAGE, SELECT, UPDATE
  ON SEQUENCE public.stores_id_seq,
              public.store_profiles_id_seq,
              public.user_tickets_id_seq,
              public.staff_schedules_id_seq,
              public.star_rewards_exchange_items_id_seq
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
    'stores_id_seq', 'store_profiles_id_seq', 'user_tickets_id_seq',
    'staff_schedules_id_seq', 'star_rewards_exchange_items_id_seq'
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
