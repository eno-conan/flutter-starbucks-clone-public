-- Issue #1295: cards（プリペイドカード）の書き込み権限とポリシーを閉じる（#1282 user_tickets の続き）
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #   個人情報（user_id・card_id）は出さず、件数だけを見る。
-- #   (1) 権限（テーブル単位）。適用前は anon・authenticated の書き込み系が true、適用後は SELECT 以外が false。
-- #     select r.rolname as role, p.priv,
-- #            has_table_privilege(r.rolname, 'public.cards', p.priv) as granted
-- #       from (select rolname from pg_roles where rolname in ('anon', 'authenticated', 'service_role')) r
-- #      cross join (values ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE'),
-- #                         ('TRUNCATE'), ('TRIGGER'), ('REFERENCES')) p(priv)
-- #      order by 1, 2;
-- #   (2) ポリシー。適用前は cards_access_policy の 1 つ。適用後は select_own_cards の 1 つで、roles は {authenticated}。
-- #     select policyname, cmd, roles, qual, with_check
-- #       from pg_policies
-- #      where schemaname = 'public' and tablename = 'cards'
-- #      order by policyname;
-- #   (3) 件数と残高の分布（残高が NULL・負・極端に大きい行があれば、適用の前に中身を確認する）。
-- #     select count(*), count(*) filter (where is_main), count(*) filter (where balance is null),
-- #            min(balance), max(balance),
-- #            percentile_disc(0.5) within group (order by balance) as median_balance
-- #       from public.cards;
-- #   (4) 1 人で 2 枚以上持つ利用者の数（アプリは getMainCard() だけで、複数枚の作り方は無い）。
-- #     select count(*) from (select user_id from public.cards group by user_id having count(*) > 1) t;
-- #   (5) 作成後に更新された行の数。正規の更新経路は無いので、1 件以上なら REST か Dashboard で手を入れた痕跡。
-- #     select count(*) from public.cards where updated_at > created_at + interval '1 second';
-- #   (6) 作成日ごとの件数。
-- #     select created_at::date as created_on, count(*) from public.cards group by 1 order by 1;
-- #   (7) リポジトリに無いオブジェクト（Dashboard や外部ツールで足したもの）が cards を触っていないか。
-- #       関数・トリガー・ビュー・cron が出たら、適用の前に扱いを決める（書き込む関数があれば 42501 になりうる）。
-- #     select p.proname, p.prosecdef from pg_proc p join pg_namespace n on n.oid = p.pronamespace
-- #      where n.nspname = 'public' and p.prosrc ilike '%cards%';
-- #     select tgname, tgenabled from pg_trigger where tgrelid = 'public.cards'::regclass and not tgisinternal;
-- #     select distinct v.relname from pg_depend d join pg_rewrite r on r.oid = d.objid
-- #       join pg_class v on v.oid = r.ev_class where d.refobjid = 'public.cards'::regclass and v.oid <> d.refobjid;
-- #     select jobname, schedule from cron.job where command ilike '%cards%';   -- pg_cron が有効なときだけ
-- #     select relowner::regrole as owner, relforcerowsecurity from pg_class where oid = 'public.cards'::regclass;
-- ###########################################################################
--
-- 変更前の問題:
--   cards には、作成時（20250315050025）から次が残っている。
--   - anon・authenticated へのテーブルの権限: INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES
--   - 本人の行に何でも書けるポリシー cards_access_policy
--     （20250904082028。FOR ALL・TO public。USING・WITH CHECK とも (SELECT auth.uid()) = user_id）
--   そのため、ログイン済みの利用者が REST（/rest/v1/cards）で次をできる。
--   - 自分のカードの balance（残高）を好きな値に書き換える。
--   - 好きな card_id でカードを追加する。card_id は UNIQUE なので、他人が将来登録する番号を先に押さえられる。
--   - 自分のカードを削除する。
--   TRUNCATE は RLS の対象外で、権限だけで通る（SQL を直接実行できる経路での話。PostgREST は TRUNCATE を公開しない）。
--   今の実害は小さい（サーバーは balance を見ず、使うのは画面の表示と決済ボタンの判定だけ）。
--   ただし、将来サーバーが残高を信用した時点で、お金の改ざんになる。
--
-- このマイグレーション:
--   1. cards_access_policy（FOR ALL）を外す。
--   2. select_own_cards を TO authenticated で作る（条件は同じ: (SELECT auth.uid()) = user_id）。
--      未ログイン（anon）は、元から auth.uid() が NULL で 0 件だった。ロールの指定を明示するだけで、見える行は変わらない。
--   3. INSERT・UPDATE・DELETE・TRUNCATE・TRIGGER・REFERENCES を PUBLIC・anon・authenticated から外す。
--      SELECT と、service_role・所有者の権限は変えない。
--   4. DO ブロックで、結果を検証する。違えば例外にして適用を止める。
--      本番に、記録外のポリシー（INSERT・UPDATE・DELETE・ALL、または select_own_cards 以外の SELECT）が
--      あった場合も、この DO ブロックが例外にして適用を止める。その場合は、中身を確認して別に扱う。
--
-- アプリの正規経路への影響: なし（lib/・server/・Edge Function・RPC・トリガー・pg_cron・seed を確認済み）。
--   - アプリに、cards への書き込み（INSERT・UPDATE・DELETE）は無い。
--   - 読み取りは card_repository.dart の getMainCard() だけ（.eq('is_main', true).maybeSingle()。user_id で絞らず RLS に頼る）。
--     呼び出しは order.dart の 1 箇所で、currentUser が null なら先に return するので、anon は読まない。
--     SELECT の権限と select_own_cards で動く。この 2 つは変わらない。
--   - ユーザー削除（auth.users の ON DELETE CASCADE）・トリガー update_cards_updated_at・seed・Dashboard は、
--     所有者の権限で動くので影響しない。
--   - 将来、入金・残高の更新が要るときは、RPC（SECURITY DEFINER）か service_role を通す。
-- 既存行への影響: なし（権限とポリシーの変更のみ。データは変えない）。
--
-- 対象外（別に扱う）:
--   - 入金・残高を更新する RPC は作らない（必要になった時点で別 Issue。条件は設計書 0010 に書く）。
--   - anon の SELECT 権限は変えない（残す。ポリシーが authenticated のみなので、anon が読める行は無い）。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（そのままコピーして使える）。
--   **戻すと、利用者が自分の残高を書き換えられる状態に戻る。戻す前に、理由を Issue に残す。**
--   （戻した後は、このファイル末尾の検証ブロックを再実行しない。）
--   GRANT INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
--     ON TABLE public.cards
--     TO anon, authenticated;
--   DROP POLICY IF EXISTS "select_own_cards" ON public.cards;
--   CREATE POLICY "cards_access_policy" ON public.cards
--     AS PERMISSIVE FOR ALL TO public
--     USING (((select auth.uid()) = user_id)) WITH CHECK (((select auth.uid()) = user_id));
-- 再実行: DROP POLICY IF EXISTS → CREATE POLICY と REVOKE は冪等。2 回適用しても成功する。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. 何でも書けるポリシーを外す
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "cards_access_policy" ON public.cards;

-- ---------------------------------------------------------------------------
-- 2. SELECT のポリシー: 本人の行だけ、authenticated に限る
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "select_own_cards" ON public.cards;

CREATE POLICY "select_own_cards"
  ON public.cards
  AS PERMISSIVE
  FOR SELECT
  TO authenticated
  USING (((SELECT auth.uid()) = user_id));

-- ---------------------------------------------------------------------------
-- 3. 権限（SELECT は残す。service_role と所有者の権限も残る）
-- ---------------------------------------------------------------------------
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES
  ON TABLE public.cards
  FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. 検証（違えば例外にして、適用を止める）
-- ---------------------------------------------------------------------------
DO $do$
DECLARE
  v_role  text;
  v_priv  text;
  v_col   text;
BEGIN
  FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    -- 書き込み系の権限（テーブル単位）が無い
    FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'TRIGGER', 'REFERENCES'] LOOP
      IF has_table_privilege(v_role, 'public.cards', v_priv) THEN
        RAISE EXCEPTION 'cards: % にテーブルの % 権限が残っています', v_role, v_priv;
      END IF;
    END LOOP;

    -- 列単位（has_column_privilege はテーブル単位の権限も含めて判定する）
    FOR v_col IN
      SELECT a.attname FROM pg_attribute a
       WHERE a.attrelid = 'public.cards'::regclass AND a.attnum > 0 AND NOT a.attisdropped
    LOOP
      FOREACH v_priv IN ARRAY ARRAY['INSERT', 'UPDATE', 'REFERENCES'] LOOP
        IF has_column_privilege(v_role, 'public.cards', v_col, v_priv) THEN
          RAISE EXCEPTION 'cards: % に列 % の % 権限が残っています', v_role, v_col, v_priv;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;

  -- PUBLIC にどの権限も無い
  IF EXISTS (
    SELECT 1
      FROM pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) AS a
     WHERE c.oid = 'public.cards'::regclass AND a.grantee = 0
  ) THEN
    RAISE EXCEPTION 'cards: PUBLIC に権限が残っています';
  END IF;

  -- authenticated の SELECT は残っている（アプリの getMainCard が読む）
  IF NOT has_table_privilege('authenticated', 'public.cards', 'SELECT') THEN
    RAISE EXCEPTION 'cards: authenticated の SELECT 権限がありません';
  END IF;

  -- anon の SELECT は残す（変えないと決めた。ポリシーが authenticated のみなので、行は見えない）
  IF NOT has_table_privilege('anon', 'public.cards', 'SELECT') THEN
    RAISE EXCEPTION 'cards: anon の SELECT 権限がありません（残す方針）';
  END IF;

  -- service_role の権限は残っている（id は uuid なので、シーケンスは無い）
  FOREACH v_priv IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] LOOP
    IF NOT has_table_privilege('service_role', 'public.cards', v_priv) THEN
      RAISE EXCEPTION 'cards: service_role の % 権限がありません', v_priv;
    END IF;
  END LOOP;

  -- RLS は有効。書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーは無く、
  -- SELECT のポリシーはちょうど 1 つで、select_own_cards・authenticated のみ・本人の行だけ
  IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = 'public.cards'::regclass) THEN
    RAISE EXCEPTION 'cards: RLS が無効です';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies p
     WHERE p.schemaname = 'public' AND p.tablename = 'cards'
       AND p.cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL')
  ) THEN
    RAISE EXCEPTION 'cards: 書き込み系（INSERT / UPDATE / DELETE / ALL）のポリシーが残っています';
  END IF;
  IF (SELECT count(*) FROM pg_policies p
       WHERE p.schemaname = 'public' AND p.tablename = 'cards' AND p.cmd = 'SELECT') <> 1 THEN
    RAISE EXCEPTION 'cards: SELECT のポリシーがちょうど 1 つではありません';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies p
     WHERE p.schemaname = 'public' AND p.tablename = 'cards' AND p.cmd = 'SELECT'
       AND p.policyname = 'select_own_cards'
       AND p.roles = ARRAY['authenticated']::name[]
  ) THEN
    RAISE EXCEPTION 'cards: SELECT のポリシーが select_own_cards（roles は {authenticated}）ではありません';
  END IF;
  -- pg_policies.qual の表記は '(( SELECT auth.uid() AS uid) = user_id)'。空白と括弧を除いて比べる
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies p
     WHERE p.schemaname = 'public' AND p.tablename = 'cards' AND p.policyname = 'select_own_cards'
       AND regexp_replace(p.qual, '[\s()]', '', 'g') = 'SELECTauth.uidASuid=user_id'
  ) THEN
    RAISE EXCEPTION 'cards: select_own_cards の条件が (SELECT auth.uid()) = user_id ではありません';
  END IF;
END
$do$;
