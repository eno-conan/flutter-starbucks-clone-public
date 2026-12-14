-- Issue #1280: 読み取り専用のマスタ 4 表（prefectures・e_tickets_promotions・e_tickets_special_offers・staff_schedules）から、
-- anon・authenticated の書き込み系の権限を取り消す（#1281・#1282・#1292 の続き）
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #   (1) 権限（テーブル単位）。適用後は、anon・authenticated とも SELECT だけが true（staff_schedules の anon は SELECT も false）。
-- #       service_role は変わらない。
-- #     select t.tbl, r.rolname as role, p.priv,
-- #            has_table_privilege(r.rolname, 'public.' || t.tbl, p.priv) as granted
-- #       from (values ('prefectures'), ('e_tickets_promotions'), ('e_tickets_special_offers'), ('staff_schedules')) t(tbl)
-- #      cross join (select rolname from pg_roles where rolname in ('anon', 'authenticated', 'service_role')) r
-- #      cross join (values ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE'),
-- #                         ('TRUNCATE'), ('TRIGGER'), ('REFERENCES')) p(priv)
-- #      order by 1, 2, 3;
-- #       PUBLIC への付与は (1) に出ない。次の 1 つは、適用の前後とも 0 行であること。
-- #     select c.relname, a.privilege_type
-- #       from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
-- #      where c.oid in ('public.prefectures'::regclass, 'public.e_tickets_promotions'::regclass,
-- #                      'public.e_tickets_special_offers'::regclass, 'public.staff_schedules'::regclass)
-- #        and a.grantee = 0;
-- #   (2) ポリシー。書き込み系（INSERT / UPDATE / DELETE / ALL）が 0 件であること。
-- #       適用の前後とも、SELECT のポリシーだけ（prefectures: read_only_prefectures、
-- #       e_tickets_*: select_for_all_users、staff_schedules: Enable read access for authenticated users）。
-- #     select tablename, policyname, cmd, roles, qual, with_check
-- #       from pg_policies
-- #      where schemaname = 'public'
-- #        and tablename in ('prefectures', 'e_tickets_promotions', 'e_tickets_special_offers', 'staff_schedules')
-- #      order by tablename, policyname;
-- #   (3) 件数（参考。このマイグレーションはデータを変えない。適用の前後で同じ値になる）。
-- #     select (select count(*) from public.prefectures) as prefectures,
-- #            (select count(*) from public.e_tickets_promotions) as e_tickets_promotions,
-- #            (select count(*) from public.e_tickets_special_offers) as e_tickets_special_offers,
-- #            (select count(*) from public.staff_schedules) as staff_schedules;
-- #   (4) バージョンと MAINTAIN。select version(); （PostgreSQL 17 以降は MAINTAIN 権限がある。このマイグレーションは取り消さない。
-- #       PostgREST 経由では使えない。気になるときは、has_table_privilege(role, tbl, 'MAINTAIN') で見る）
-- #   適用前の (1) の結果は、戻し方のために控えておく（Issue に貼る）。
-- #   (1) の適用前の結果が、すでに「SELECT だけ」なら、本番は取り消し済み（このマイグレーションは、リポジトリと本番をそろえるもの）。
-- #   (2) の結果が上の想定と違う（Dashboard で足した、リポジトリに無いポリシーがある）ときは、
-- #   末尾の DO ブロックが例外で適用を止める（db push のトランザクションごと戻る。権限が中途半端になることは無い）。
-- #   止まったら、ポリシーの扱いを先に決めてから、適用し直す。
-- ###########################################################################
--
-- 変更前の問題:
--   - prefectures は、作成時（20250301064244）にテーブルの権限の指定が無く、Supabase の既定の権限
--     （ALTER DEFAULT PRIVILEGES。リポジトリの外）で、anon・authenticated に全権限（INSERT・UPDATE・DELETE・TRUNCATE・
--     TRIGGER・REFERENCES を含む）が付く。取り消すマイグレーションは無く、20261020120000 は、anon・authenticated の SELECT と
--     service_role の権限を足しただけ（書き込み系の取り消しは無い）。
--     書き込みを防いでいるのは RLS だけ（SELECT のポリシー read_only_prefectures のみ。20260820011334）。
--   - e_tickets_promotions・e_tickets_special_offers・staff_schedules は、#554 の 20260223222233 で取り消し済み
--     （e_tickets_*: anon・authenticated とも SELECT だけ。staff_schedules: anon は無し、authenticated は SELECT だけ）。
--     ただし、それを保証する DB 側の検査（pgTAP・DO ブロック）が無く、のちの変更で外れても気づけない。
--   RLS が無効になる、または書き込みのポリシーが足される、といった変更が起きた時点で、
--   利用者が都道府県マスタ・チケットのプロモーション・スタッフのシフトを書き換えられる状態になる。
--   TRUNCATE は RLS の対象外。
--
-- このマイグレーション:
--   1. INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES を PUBLIC・anon・authenticated から外す（4 表）。
--      SELECT と、service_role・所有者の権限は変えない。取り消し済みの 3 表では、何も変わらない（冪等）。
--   2. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--
-- アプリの正規経路への影響: なし（lib/・server/・Edge Function・pg_cron・RPC・seed を確認済み）。
--   - 4 表に書く経路は、lib/・server/・Edge Function・pg_cron・RPC のどこにも無い。
--     lib/ は、4 表のどれも直接は参照していない（読むのは RPC 経由。staff_schedules は get_store_wait_times（SECURITY DEFINER）が
--     読み取るだけ。e_tickets_* は get_user_available_tickets などの RPC が読み取るだけ。どれも SELECT しか使わず、SELECT は残す）。
--   - prefectures・staff_schedules を参照する外部キー（stores・user_profile_details・staff_schedules 自身など）は、
--     REFERENCES・TRIGGER を外しても、検査もトリガーの動作も止まらない（所有者の権限で動く）。
--   - 書くのは seed.sql（所有者 postgres の権限）と、所有者・service_role として動く既存の pgTAP だけ。
--   - 将来、これらを書き換える機能が要るときは、service_role か RPC（SECURITY DEFINER）を通す。
-- 既存行への影響: なし（権限の変更のみ。データは変えない。トリガー・制約も変えない）。
--
-- 対象外（別に扱う）:
--   - SELECT のポリシー・権限は変えない（作り直さない）。
--   - 次の表は、別の Issue のマイグレーションで扱い済み: campaign_settings（#1281）、user_tickets（#1282）、
--     star_rewards_exchange_items・kv_store_aac956c6（#1292）、cards（#1295）、store_profiles（20261102130000）。
--
-- 戻し方: 新しいマイグレーションで、適用前に控えた権限（上の確認 SQL (1) の結果）の状態に戻す。
--   **戻すと、書き込みを防ぐのが RLS だけの状態に戻る。戻す前に、理由を Issue に残す。**
--   （戻した後は、このファイル末尾の検証ブロックを再実行しない。例外になる。）
--   e_tickets_promotions・e_tickets_special_offers・staff_schedules は、#554（20260223222233）の時点ですでに
--   書き込み権限が無く、このマイグレーションは何も変えない。この 3 表には、GRANT を戻さない
--   （戻すと、変更前より広くなる。staff_schedules の anon には、SELECT も無かった）。
--   戻す対象は、適用前に書き込み系の権限が付いていた表だけ（リポジトリ上は prefectures）。次は prefectures の例:
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.prefectures TO anon, authenticated;
--   （適用前の本番の権限が、これより狭かった場合は、控えた権限に合わせる。）
-- 再実行: REVOKE は冪等。2 回適用しても成功する。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 0. 本番にだけ残っていた、リポジトリに無い書き込みポリシーを外す
--    本番の prefectures に all_access_prefectures（ALL・public・using true）があり、
--    SELECT 以外も誰にでも許していた（Dashboard で足された差分）。無ければ何もしない。
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "all_access_prefectures" ON "public"."prefectures";

-- ---------------------------------------------------------------------------
-- 1. 権限（SELECT は残す。service_role と所有者の権限も残る）
-- ---------------------------------------------------------------------------
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
  ON TABLE public.prefectures,
           public.e_tickets_promotions,
           public.e_tickets_special_offers,
           public.staff_schedules
  FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. 検証（違えば例外にして、適用を止める）
-- ---------------------------------------------------------------------------
DO $do$
DECLARE
  v_table text;
  v_role  text;
  v_priv  text;
  v_col   text;
BEGIN
  FOREACH v_table IN ARRAY ARRAY['prefectures', 'e_tickets_promotions', 'e_tickets_special_offers', 'staff_schedules'] LOOP
    FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
      -- 書き込み系の権限（テーブル単位）が無い
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES'] LOOP
        IF has_table_privilege(v_role, 'public.' || v_table, v_priv) THEN
          RAISE EXCEPTION '%: % にテーブルの % 権限が残っています', v_table, v_role, v_priv;
        END IF;
      END LOOP;

      -- 列単位（has_column_privilege はテーブル単位の権限も含めて判定する）
      FOR v_col IN
        SELECT a.attname FROM pg_attribute a
         WHERE a.attrelid = ('public.' || v_table)::regclass AND a.attnum > 0 AND NOT a.attisdropped
      LOOP
        FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'REFERENCES'] LOOP
          IF has_column_privilege(v_role, 'public.' || v_table, v_col, v_priv) THEN
            RAISE EXCEPTION '%: % に列 % の % 権限が残っています', v_table, v_role, v_col, v_priv;
          END IF;
        END LOOP;
      END LOOP;

      -- SELECT は残っている（staff_schedules の anon は、#554 から権限が無いままにする）
      IF NOT (v_table = 'staff_schedules' AND v_role = 'anon')
         AND NOT has_table_privilege(v_role, 'public.' || v_table, 'SELECT') THEN
        RAISE EXCEPTION '%: % の SELECT 権限がありません', v_table, v_role;
      END IF;
    END LOOP;

    -- staff_schedules の anon に、どの権限も無い（#554 の状態を保つ）
    -- （has_table_privilege は、テーブル単位の権限だけを見る。列単位の SELECT は has_any_column_privilege で見る）
    IF v_table = 'staff_schedules'
       AND (has_table_privilege('anon', 'public.staff_schedules', 'SELECT')
            OR has_any_column_privilege('anon', 'public.staff_schedules', 'SELECT')) THEN
      RAISE EXCEPTION 'staff_schedules: anon に SELECT 権限（テーブル単位または列単位）が残っています';
    END IF;

    -- PUBLIC にどの権限も無い
    IF EXISTS (
      SELECT 1
        FROM pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) AS a
       WHERE c.oid = ('public.' || v_table)::regclass AND a.grantee = 0
    ) THEN
      RAISE EXCEPTION '%: PUBLIC に権限が残っています', v_table;
    END IF;

    -- service_role の権限は残っている
    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] LOOP
      IF NOT has_table_privilege('service_role', 'public.' || v_table, v_priv) THEN
        RAISE EXCEPTION '%: service_role の % 権限がありません', v_table, v_priv;
      END IF;
    END LOOP;

    -- RLS は有効。書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーは無い
    IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = ('public.' || v_table)::regclass) THEN
      RAISE EXCEPTION '%: RLS が無効です', v_table;
    END IF;
    IF EXISTS (
      SELECT 1 FROM pg_policies p
       WHERE p.schemaname = 'public' AND p.tablename = v_table
         AND p.cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL')
    ) THEN
      RAISE EXCEPTION '%: 書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが残っています', v_table;
    END IF;
  END LOOP;

  -- ID 用シーケンスの service_role の USAGE は残っている（anon・authenticated は 20261109100000・20261110100000 で外し済み）。
  -- この権限の出どころは、Supabase の既定の権限（ALTER DEFAULT PRIVILEGES。リポジトリの外）が前提。
  -- 既定の権限が違う環境（素の PostgreSQL など）では、この検査が例外になる。
  FOREACH v_table IN ARRAY ARRAY['prefectures_id_seq', 'e_tickets_promotions_id_seq', 'e_tickets_special_offers_id_seq', 'staff_schedules_id_seq'] LOOP
    IF NOT has_sequence_privilege('service_role', 'public.' || v_table, 'USAGE') THEN
      RAISE EXCEPTION '%: service_role の USAGE 権限がありません', v_table;
    END IF;
  END LOOP;
END
$do$;
