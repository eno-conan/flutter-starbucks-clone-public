-- Issue #1296: 「本人の行」の 7 表（carts・carts_detail・user_fcm_tokens・user_mail_settings・user_nickname・
--              user_profile_details・poc_realtime）から、使われていないテーブルの権限を取り消す（#1292 の続き）
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する。値・ID は出さない）
-- #   (1) 権限（テーブル単位）。7 表 × 3 ロール × 7 権限。
-- #       適用前: anon・authenticated・service_role とも、全表で 7 権限すべてが true。
-- #       適用後（anon・authenticated。service_role は全部 true のまま変わらない）:
-- #         anon           : 全表で SELECT だけ true
-- #         authenticated  : 全表で SELECT が true。TRUNCATE・TRIGGER・REFERENCES は全表で false。
-- #                          INSERT・UPDATE・DELETE は、下の表のとおり。
-- #                            carts              INSERT=true  UPDATE=true  DELETE=true
-- #                            carts_detail       INSERT=true  UPDATE=false DELETE=true
-- #                            user_fcm_tokens    INSERT=true  UPDATE=true  DELETE=true
-- #                            user_mail_settings INSERT=false UPDATE=false DELETE=false
-- #                            user_nickname      INSERT=true  UPDATE=true  DELETE=true
-- #                            user_profile_details INSERT=false UPDATE=false DELETE=false
-- #                            poc_realtime       INSERT=true  UPDATE=false DELETE=false
-- #     select t.tbl as table_name, r.rolname as role, p.priv,
-- #            has_table_privilege(r.rolname, format('public.%I', t.tbl), p.priv) as granted
-- #       from (values ('carts'), ('carts_detail'), ('user_fcm_tokens'), ('user_mail_settings'),
-- #                    ('user_nickname'), ('user_profile_details'), ('poc_realtime')) t(tbl)
-- #      cross join (select rolname from pg_roles where rolname in ('anon', 'authenticated', 'service_role')) r
-- #      cross join (values ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE'),
-- #                         ('TRUNCATE'), ('TRIGGER'), ('REFERENCES')) p(priv)
-- #      order by 1, 2, 3;
-- #   (2) ポリシー。適用の前後で同じ（このマイグレーションはポリシーを変えない）。
-- #     select tablename, policyname, cmd, roles
-- #       from pg_policies
-- #      where schemaname = 'public'
-- #        and tablename in ('carts', 'carts_detail', 'user_fcm_tokens', 'user_mail_settings',
-- #                          'user_nickname', 'user_profile_details', 'poc_realtime')
-- #      order by tablename, policyname;
-- #   (3) PUBLIC への権限（0 行になる）。
-- #     select c.relname
-- #       from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
-- #      where c.oid in ('public.carts'::regclass, 'public.carts_detail'::regclass, 'public.user_fcm_tokens'::regclass,
-- #                      'public.user_mail_settings'::regclass, 'public.user_nickname'::regclass,
-- #                      'public.user_profile_details'::regclass, 'public.poc_realtime'::regclass)
-- #        and a.grantee = 0;
-- #   (4) 件数（参考。このマイグレーションはデータを変えない。適用の前後で同じ値になる）。
-- #     select (select count(*) from public.carts) as carts,
-- #            (select count(*) from public.carts_detail) as carts_detail,
-- #            (select count(*) from public.user_fcm_tokens) as user_fcm_tokens,
-- #            (select count(*) from public.user_mail_settings) as user_mail_settings,
-- #            (select count(*) from public.user_nickname) as user_nickname,
-- #            (select count(*) from public.user_profile_details) as user_profile_details,
-- #            (select count(*) from public.poc_realtime) as poc_realtime;
-- #   権限が想定と違う（Dashboard で足した権限がある、など）ときは、末尾の DO ブロックが例外で適用を止める
-- #   （db push のトランザクションごと戻る。権限が中途半端になることは無い）。
-- ###########################################################################
--
-- 変更前の問題:
--   7 表には、作成時から、anon・authenticated へのテーブルの全権限
--   （SELECT・INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES）が付いたままになっている。
--   書き込みを防いでいるのは RLS のポリシーだけで、次の問題がある。
--   - TRUNCATE は RLS の対象外。ログイン済みの利用者（authenticated）なら、REST ではなく SQL を直接流せる経路
--     （将来の RPC・誤った GRANT など）が 1 つできた時点で、全員の行を消せる。
--   - アプリが使わない書き込みも許したままになっている（carts_detail の UPDATE、mail・profile の全書き込み、
--     poc_realtime の UPDATE・DELETE）。ポリシーを 1 つ誤る・緩めると、そのまま通る。
--   - anon に書き込みの経路は無いのに、書き込み権限がある（ポリシーが TO public の表では、ポリシー次第で通りうる）。
--   - user_mail_settings・user_profile_details の `*_deny_delete`（DELETE・USING (false)）は **permissive** なので、
--     ALL の本人ポリシー（`*_access_policy`）と OR になり、効いていなかった。本人の行の DELETE が通っていた。
--     DELETE 権限を外すと、これが実際に塞がる（ポリシー自体は変えず残す）。
--
-- このマイグレーション（権限だけを変える。ポリシー・データ・制約・トリガーは変えない）:
--   1. 全表で、PUBLIC・anon・authenticated から TRUNCATE・TRIGGER・REFERENCES を外す。
--   2. 全表で、PUBLIC・anon から INSERT・UPDATE・DELETE を外す。
--      anon の書き込み経路は無い。FCM トークンを空にする処理は、signOut より前に authenticated で実行される
--      （lib/services/auth_service.dart:156 → :161）。
--   3. authenticated は、表ごとに、アプリが使う I/U/D だけを残し、他を外す。
--        carts                INSERT・UPDATE・DELETE を残す（外さない）
--        carts_detail         INSERT・DELETE を残す。UPDATE を外す
--        user_fcm_tokens      INSERT・UPDATE・DELETE を残す（外さない）
--        user_mail_settings   INSERT・UPDATE・DELETE を外す
--        user_nickname        INSERT・UPDATE・DELETE を残す（外さない）
--        user_profile_details INSERT・UPDATE・DELETE を外す
--        poc_realtime         INSERT を残す。UPDATE・DELETE を外す
--      SELECT（anon・authenticated とも全表）と、service_role・所有者の権限は変えない。
--   4. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--
-- アプリの正規経路への影響: なし（lib/・supabase_schema/supabase/functions・RPC・関数・seed.sql を確認済み）。
--   - carts: upsert（INSERT + UPDATE）lib/data/repository/cart.dart:42、delete :49。
--   - carts_detail: insert :56・:100、delete :48・:106。UPDATE は呼ばれていない。
--   - user_fcm_tokens: lib/data/repository/user_fcm_tokens.dart の update :44・:74・:132、insert :81、delete :112。
--   - user_nickname: upsert lib/data/repository/nickname_repository.dart:23、delete :28。
--   - poc_realtime: insert lib/poc/providers/poc_realtime_provider.dart:142。
--   - user_mail_settings・user_profile_details: クライアントの書き込みは無い。書くのは Edge Function completeSignup
--     （service_role。supabase_schema/supabase/functions/completeSignup/index.ts:150・:156）。
--   - DB 側の関数のうち、carts・carts_detail を消す cleanup_abandoned_carts は SECURITY DEFINER（所有者の権限で動く）。
--     他に、この 7 表へ書く SECURITY INVOKER の関数・RPC・pg_cron・seed.sql は無い。
--   - REFERENCES・TRIGGER を外しても、外部キーの検査・トリガー（update_user_fcm_tokens_updated_at、
--     update_user_mail_settings_timestamp など）の動作は止まらない（所有者の権限で動く）。
--     tests/database/product_master_write_lockdown.test.sql の carts_detail の INSERT で確かめ済み。
--   - 使われていないリポジトリ（UserMailSettingsRepository・UserProfileDetailsRepository）は、権限を外した後に呼ぶと
--     42501 になるが、呼び出し元が無いので影響しない。削除はしない。
-- 既存行への影響: なし（権限の変更のみ。データは変えない）。
--
-- ポリシーを残す理由（#1282 でポリシーを削除した前例とは違う扱い）:
--   carts_detail の UPDATE ポリシー、user_mail_settings・user_profile_details の ALL ポリシー（と *_deny_delete）は、
--   権限を外すと使われなくなる。ただし、すでに本人の行に限られていて緩くないので、そのまま残す。
--   残しておけば、戻すときに GRANT だけで済む（ポリシーを作り直す必要が無い）。
--   #1282 は、無条件で許すポリシー（緩い穴）を消したので、残す理由が無かった。
--
-- 対象外（別に扱う）:
--   - cards: #1295 で扱う（別セッション。版 20261114100000）。
--   - poc_realtime の SELECT ポリシー "Anyone can view poc_realtime records"（TO public・USING (true)）と、表の DROP。
--   - 前半のマイグレーション 20261115100000 は carts_detail・poc_realtime の INSERT ポリシーを本人の行に限った。
--     このマイグレーションと合わせて 1 つの対応（ポリシー + 権限）になる。
--
-- 戻し方: 新しいマイグレーションで、表ごとに次を実行する（そのままコピーして使える。変更前は全表がこの状態）。
--   **戻すと、書き込みを防ぐのが RLS だけの状態に戻る。戻す前に、理由を Issue に残す。**
--   （戻した後は、このファイル末尾の検証ブロックを再実行しない。例外になる。）
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.carts TO anon, authenticated;
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.carts_detail TO anon, authenticated;
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.user_fcm_tokens TO anon, authenticated;
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.user_mail_settings TO anon, authenticated;
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.user_nickname TO anon, authenticated;
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.user_profile_details TO anon, authenticated;
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.poc_realtime TO anon, authenticated;
-- 再実行: REVOKE は冪等。2 回適用しても成功する。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. 権限（SELECT は残す。service_role と所有者の権限も残る）
-- ---------------------------------------------------------------------------

-- carts: authenticated の INSERT・UPDATE・DELETE は残す（upsert と delete）
REVOKE TRUNCATE, TRIGGER, REFERENCES ON TABLE public.carts FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.carts FROM PUBLIC, anon;

-- carts_detail: authenticated の INSERT・DELETE は残す。UPDATE は外す
REVOKE TRUNCATE, TRIGGER, REFERENCES ON TABLE public.carts_detail FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.carts_detail FROM PUBLIC, anon;
REVOKE UPDATE ON TABLE public.carts_detail FROM authenticated;

-- user_fcm_tokens: authenticated の INSERT・UPDATE・DELETE は残す
REVOKE TRUNCATE, TRIGGER, REFERENCES ON TABLE public.user_fcm_tokens FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.user_fcm_tokens FROM PUBLIC, anon;

-- user_mail_settings: クライアントの書き込みは無い（書くのは service_role）。authenticated の I/U/D も外す
REVOKE TRUNCATE, TRIGGER, REFERENCES ON TABLE public.user_mail_settings FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.user_mail_settings FROM PUBLIC, anon, authenticated;

-- user_nickname: authenticated の INSERT・UPDATE・DELETE は残す（upsert と delete）
REVOKE TRUNCATE, TRIGGER, REFERENCES ON TABLE public.user_nickname FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.user_nickname FROM PUBLIC, anon;

-- user_profile_details: クライアントの書き込みは無い（書くのは service_role）。authenticated の I/U/D も外す
REVOKE TRUNCATE, TRIGGER, REFERENCES ON TABLE public.user_profile_details FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.user_profile_details FROM PUBLIC, anon, authenticated;

-- poc_realtime: authenticated の INSERT は残す。UPDATE・DELETE は外す
REVOKE TRUNCATE, TRIGGER, REFERENCES ON TABLE public.poc_realtime FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.poc_realtime FROM PUBLIC, anon;
REVOKE UPDATE, DELETE ON TABLE public.poc_realtime FROM authenticated;

-- ---------------------------------------------------------------------------
-- 2. 検証（違えば例外にして、適用を止める）
-- ---------------------------------------------------------------------------
DO $do$
DECLARE
  v_table    text;
  v_keep     text[];  -- authenticated に残す INSERT・UPDATE・DELETE
  v_rel      regclass;
  v_role     text;
  v_priv     text;
  v_col      text;
  v_expected boolean;
BEGIN
  FOR v_table, v_keep IN
    SELECT t.tbl, t.keep
      FROM (VALUES
        ('carts',                ARRAY['INSERT', 'UPDATE', 'DELETE']),
        ('carts_detail',         ARRAY['INSERT', 'DELETE']),
        ('user_fcm_tokens',      ARRAY['INSERT', 'UPDATE', 'DELETE']),
        ('user_mail_settings',   ARRAY[]::text[]),
        ('user_nickname',        ARRAY['INSERT', 'UPDATE', 'DELETE']),
        ('user_profile_details', ARRAY[]::text[]),
        ('poc_realtime',         ARRAY['INSERT'])
      ) AS t(tbl, keep)
  LOOP
    v_rel := format('public.%I', v_table)::regclass;

    FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
      -- 全表で、TRUNCATE・TRIGGER・REFERENCES（テーブル単位）が無い
      FOREACH v_priv IN ARRAY ARRAY['TRUNCATE', 'TRIGGER', 'REFERENCES'] LOOP
        IF has_table_privilege(v_role, v_rel, v_priv) THEN
          RAISE EXCEPTION '%: % にテーブルの % 権限が残っています', v_table, v_role, v_priv;
        END IF;
      END LOOP;

      -- 列単位の REFERENCES が無い（has_column_privilege はテーブル単位の権限も含めて判定する）
      FOR v_col IN
        SELECT a.attname FROM pg_attribute a
         WHERE a.attrelid = v_rel AND a.attnum > 0 AND NOT a.attisdropped
      LOOP
        IF has_column_privilege(v_role, v_rel, v_col, 'REFERENCES') THEN
          RAISE EXCEPTION '%: % に列 % の REFERENCES 権限が残っています', v_table, v_role, v_col;
        END IF;
        -- anon は、列単位の INSERT・UPDATE も無い
        IF v_role = 'anon' THEN
          FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE'] LOOP
            IF has_column_privilege(v_role, v_rel, v_col, v_priv) THEN
              RAISE EXCEPTION '%: anon に列 % の % 権限が残っています', v_table, v_col, v_priv;
            END IF;
          END LOOP;
        END IF;
      END LOOP;

      -- SELECT は残っている
      IF NOT has_table_privilege(v_role, v_rel, 'SELECT') THEN
        RAISE EXCEPTION '%: % の SELECT 権限がありません', v_table, v_role;
      END IF;
    END LOOP;

    -- anon: INSERT・UPDATE・DELETE（テーブル単位）が無い
    FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE'] LOOP
      IF has_table_privilege('anon', v_rel, v_priv) THEN
        RAISE EXCEPTION '%: anon にテーブルの % 権限が残っています', v_table, v_priv;
      END IF;
    END LOOP;

    -- authenticated: INSERT・UPDATE・DELETE が、残す権限と完全に一致する（残す権限がある・外す権限が無い）
    FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE'] LOOP
      v_expected := v_priv = ANY (v_keep);
      IF has_table_privilege('authenticated', v_rel, v_priv) IS DISTINCT FROM v_expected THEN
        RAISE EXCEPTION '%: authenticated の % 権限が想定と違います（想定: %）', v_table, v_priv, v_expected;
      END IF;
    END LOOP;

    -- PUBLIC にどの権限も無い
    IF EXISTS (
      SELECT 1
        FROM pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) AS a
       WHERE c.oid = v_rel AND a.grantee = 0
    ) THEN
      RAISE EXCEPTION '%: PUBLIC に権限が残っています', v_table;
    END IF;

    -- service_role の権限は残っている
    FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] LOOP
      IF NOT has_table_privilege('service_role', v_rel, v_priv) THEN
        RAISE EXCEPTION '%: service_role の % 権限がありません', v_table, v_priv;
      END IF;
    END LOOP;

    -- RLS は有効（ポリシーはこのマイグレーションで変えないので、ポリシーは検査しない）
    IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = v_rel) THEN
      RAISE EXCEPTION '%: RLS が無効です', v_table;
    END IF;
  END LOOP;
END
$do$;
