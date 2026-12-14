-- Issue #1292: kv_store_aac956c6 の書き込み権限を、anon・authenticated から取り消す（#1281・#1282 の続き）
--
-- ###########################################################################
-- # 本番の事前確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #   (1) 権限（テーブル単位）。
-- #     select r.rolname as role, p.priv,
-- #            has_table_privilege(r.rolname, 'public.kv_store_aac956c6', p.priv) as granted
-- #       from (select rolname from pg_roles where rolname in ('anon', 'authenticated', 'service_role')) r
-- #      cross join (values ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE'),
-- #                         ('TRUNCATE'), ('TRIGGER'), ('REFERENCES')) p(priv)
-- #      order by 1, 2;
-- #   (2) ポリシー。書き込み系（INSERT / UPDATE / DELETE / ALL）が 0 件であること。
-- #       **SELECT のポリシーが、anon に読める形（roles に public か anon を含み、qual が true など）でないか、も見る。**
-- #       このマイグレーションは SELECT を変えない。anon に全行が読めるなら、書き込みより重い問題なので、
-- #       適用とは別に、優先度を高くして Issue を起票する（中身にセッション・トークンなどが無いかも、(3) の件数と合わせて見る）。
-- #     select policyname, cmd, roles, qual, with_check
-- #       from pg_policies
-- #      where schemaname = 'public' and tablename = 'kv_store_aac956c6'
-- #      order by policyname;
-- #   (3) 件数・所有者・書き込みの実績（pg_stat_user_tables の累計。統計のリセット以降の値）。
-- #     select count(*) from public.kv_store_aac956c6;
-- #     select tableowner from pg_tables where schemaname = 'public' and tablename = 'kv_store_aac956c6';
-- #     select n_tup_ins, n_tup_upd, n_tup_del, last_autovacuum
-- #       from pg_stat_user_tables
-- #      where schemaname = 'public' and relname = 'kv_store_aac956c6';
-- #   (4) Dashboard の Edge Functions に、この表を使う関数（make-server-* など）が無いこと。
-- #       あれば、関数のコードを開き、service_role の鍵で createClient しているか（書き込みが 42501 にならないか）を確かめる。
-- #       適用後は、Edge Function のログで 42501 が増えていないかを見る。
-- #   (5) 次の 2 点も見る。
-- #       - (3) の tableowner が postgres でなければ、REVOKE が効かず、末尾の検査が例外で適用を止める
-- #         （db push 全体が止まり、後続のマイグレーションも流れない）。適用の前に、所有者の権限で REVOKE するか、扱いを決める。
-- #       - (1) の service_role の行がすべて true であること（false があると、末尾の検査が例外で適用を止める）。
-- #       - select version(); （PostgreSQL 17 以降は MAINTAIN 権限がある。このマイグレーションは取り消さない。PostgREST 経由では使えない）
-- #   (3)(4) で書き込みの実績や使う関数があれば、適用の前に扱いを決める（下の「アプリの正規経路への影響」）。
-- ###########################################################################
--
-- 背景:
--   kv_store_aac956c6 は、リポジトリに作成マイグレーションが無い（20260310000001 の DROP INDEX だけ）。
--   外部ツールがリポジトリの外で作った表と推定している（未確認）。
--   そのため、ローカルと CI（supabase start でマイグレーションを最初から適用）には存在しない。
--   表が無い環境では、NOTICE を出して何もしない（db reset が失敗しないように、全体を 1 つの DO ブロックにしている）。
--
-- 変更前の問題（本番の棚卸し）:
--   anon・authenticated に、テーブルの INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES が付いている。
--   書き込みのポリシーは 0 件で、RLS が有効。書き込みを防いでいるのは RLS だけ。TRUNCATE は RLS の対象外。
--
-- このマイグレーション（表があるときだけ）:
--   1. INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES を PUBLIC・anon・authenticated から外す。
--      service_role・所有者の権限は変えない。
--   2. 同じ DO ブロックの中で検査する（書き込み系 6 権限と列単位の権限が無い／PUBLIC に書き込み系の権限が無い／
--      RLS が有効／書き込み系ポリシーが 0 件／service_role の 4 権限が残っている）。違えば例外にして適用を止める。
--
-- アプリの正規経路への影響: リポジトリのアプリ・Edge Function に、この表への参照は無い。
--   ただし、リポジトリの外の関数（例: Dashboard で作った Edge Function）が anon・authenticated の鍵で書いていれば、
--   適用後は 42501 になる。上の事前確認 (3)(4) で見る。service_role の鍵で書く関数は影響を受けない。
-- 既存行への影響: なし（権限の変更のみ。データは変えない）。
--
-- 対象外（別に扱う）:
--   - SELECT の権限・ポリシーは変えない・検査しない。外すか、表ごと DROP するかは、本番で確認してから別 Issue で決める。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（表がある場合だけ GRANT する。そのままコピーして使える）。
--   **戻すと、書き込みを防ぐのが RLS だけの状態に戻る。戻す前に、理由を Issue に残す。**
--   （戻した後は、このファイルの検査を再実行しない。例外になる。）
--   DO $revert$
--   BEGIN
--     IF to_regclass('public.kv_store_aac956c6') IS NOT NULL THEN
--       GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.kv_store_aac956c6 TO anon, authenticated;
--     END IF;
--   END
--   $revert$;
-- 再実行: REVOKE は冪等。2 回適用しても成功する。
-- ============================================================================

DO $do$
DECLARE
  v_role  text;
  v_priv  text;
  v_col   text;
BEGIN
  IF to_regclass('public.kv_store_aac956c6') IS NULL THEN
    RAISE NOTICE 'kv_store_aac956c6 が存在しないため、何もしません（ローカル・CI ではこの表は作られない）';
    RETURN;
  END IF;

  -- 1. 権限（SELECT は変えない。service_role と所有者の権限も残る）
  EXECUTE format(
    'REVOKE INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON TABLE public.%I FROM PUBLIC, anon, authenticated',
    'kv_store_aac956c6');

  -- 2. 検証（違えば例外にして、適用を止める）
  FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES'] LOOP
      IF has_table_privilege(v_role, 'public.kv_store_aac956c6', v_priv) THEN
        RAISE EXCEPTION 'kv_store_aac956c6: % にテーブルの % 権限が残っています', v_role, v_priv;
      END IF;
    END LOOP;

    -- 列単位（has_column_privilege はテーブル単位の権限も含めて判定する）
    FOR v_col IN
      SELECT a.attname FROM pg_attribute a
       WHERE a.attrelid = 'public.kv_store_aac956c6'::regclass AND a.attnum > 0 AND NOT a.attisdropped
    LOOP
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'REFERENCES'] LOOP
        IF has_column_privilege(v_role, 'public.kv_store_aac956c6', v_col, v_priv) THEN
          RAISE EXCEPTION 'kv_store_aac956c6: % に列 % の % 権限が残っています', v_role, v_col, v_priv;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;

  -- PUBLIC に書き込み系の権限が無い（SELECT は見ない）
  IF EXISTS (
    SELECT 1
      FROM pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) AS a
     WHERE c.oid = 'public.kv_store_aac956c6'::regclass AND a.grantee = 0
       AND a.privilege_type IN ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES')
  ) THEN
    RAISE EXCEPTION 'kv_store_aac956c6: PUBLIC に書き込み系の権限が残っています';
  END IF;

  -- service_role の権限は残っている
  FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] LOOP
    IF NOT has_table_privilege('service_role', 'public.kv_store_aac956c6', v_priv) THEN
      RAISE EXCEPTION 'kv_store_aac956c6: service_role の % 権限がありません', v_priv;
    END IF;
  END LOOP;

  -- RLS は有効。書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーは無い
  IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.kv_store_aac956c6'::regclass) THEN
    RAISE EXCEPTION 'kv_store_aac956c6: RLS が無効です';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies p
     WHERE p.schemaname = 'public' AND p.tablename = 'kv_store_aac956c6'
       AND p.cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL')
  ) THEN
    RAISE EXCEPTION 'kv_store_aac956c6: 書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーがあります';
  END IF;
END
$do$;
