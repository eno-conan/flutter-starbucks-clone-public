-- Issue #1296: carts_detail・poc_realtime の INSERT ポリシーを、本人の行だけに限定する（#977 の carts の続き）
--
-- ###########################################################################
-- # 適用前後の確認（読み取りだけ。Dashboard の SQL Editor で実行する）
-- #   (1) 2 表の INSERT（または ALL）のポリシー。
-- #       適用前:
-- #         carts_detail: "Insert policy for carts_detail"（roles は {authenticated}・with_check は true）
-- #         poc_realtime: "Authenticated users can insert poc_realtime records"
-- #                       （roles は {public}・with_check は (( SELECT auth.role() AS role) = 'authenticated'::text)）
-- #       適用後（どちらも 1 行ずつ。roles は {authenticated}・with_check は (( SELECT auth.uid() AS uid) = user_id)）。
-- #     select tablename, policyname, cmd, roles, with_check
-- #       from pg_policies
-- #      where schemaname = 'public' and tablename in ('carts_detail', 'poc_realtime')
-- #        and cmd in ('INSERT', 'ALL')
-- #      order by tablename, policyname;
-- #   (2) RLS が有効か（どちらも true）。
-- #     select relname, relrowsecurity
-- #       from pg_class
-- #      where oid in ('public.carts_detail'::regclass, 'public.poc_realtime'::regclass)
-- #      order by relname;
-- #   (3) 件数（参考。このマイグレーションはデータを変えない。適用の前後で同じ値になる）。
-- #     select (select count(*) from public.carts_detail) as carts_detail,
-- #            (select count(*) from public.poc_realtime) as poc_realtime;
-- #   (1) の結果が上の 1 行ずつと違う（Dashboard で足した、名前の違う緩い INSERT ポリシーがある）ときは、
-- #   末尾の DO ブロックが例外で適用を止める（db push のトランザクションごと戻る）。
-- #   止まったら、そのポリシーの扱いを先に決めてから、適用し直す。
-- ###########################################################################
--
-- 変更前の問題:
--   - carts_detail: "Insert policy for carts_detail"（20250506065820）が `TO authenticated WITH CHECK (true)` のまま。
--     SELECT・UPDATE・DELETE は 20250902231758 で本人の行（user_id = auth.uid()）に限られたが、INSERT だけ残った。
--     ログイン済みの利用者なら、REST（/rest/v1/carts_detail）から他人の user_id で明細を作れる
--     （外部キーが carts(user_id) 宛てなので、相手が carts の行を持っていれば通る）。
--     他人のカートに商品を紛れ込ませ、他人の注文の中身を変えられる。
--   - poc_realtime: "Authenticated users can insert poc_realtime records"（20260310000003 で作り直し）が
--     `TO public WITH CHECK ((select auth.role()) = 'authenticated')`。user_id の条件が無いので、
--     ログイン済みなら他人の user_id で行を作れる。
--
-- このマイグレーション:
--   2 表とも、INSERT ポリシーを同じ名前のまま作り直し、`TO authenticated`・本人の行（(SELECT auth.uid()) = user_id）に限る。
--   末尾の DO ブロックで結果を検証し、違えば例外にして適用を止める。
--
-- アプリの正規経路への影響: なし。
--   - carts_detail への書き込みの user_id は、いずれも authService.getUserId()（ログイン済み本人）の値
--     （lib/data/repository/cart.dart、histories.dart）。本人の行に限っても、正規の経路は変わらない。
--   - poc_realtime は、アプリが user.id を入れて INSERT する（lib/poc/providers/poc_realtime_provider.dart）。本人の行なので変わらない。
-- 既存行への影響: なし（新規の INSERT だけに効く。データ・制約・他のポリシーは変えない）。
--
-- 対象外（別に扱う）:
--   - 権限（GRANT）の取り消し: 次のマイグレーション 20261115110000 で扱う。
--   - poc_realtime の SELECT ポリシー "Anyone can view poc_realtime records"（TO public・USING (true)）:
--     anon が PoC 利用者の user_id の一覧を読める。別の Issue で扱う。
--   - poc_realtime のテーブルの DROP: PoC 画面と同時に判断する。
--   - carts_detail の SELECT・UPDATE・DELETE ポリシー（すでに本人の行に限られている）。
--
-- 戻し方: 新しいマイグレーションで、次を実行する（そのままコピーして使える）。
--   **戻すと穴が開き直る（他人の user_id で INSERT できる）。戻す前に、理由を Issue に残す。**
--   （戻した後は、このファイル末尾の検証ブロックを再実行しない。例外になる。）
--   DROP POLICY IF EXISTS "Insert policy for carts_detail" ON public.carts_detail;
--   CREATE POLICY "Insert policy for carts_detail" ON public.carts_detail
--     AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (true);
--   DROP POLICY IF EXISTS "Authenticated users can insert poc_realtime records" ON public.poc_realtime;
--   CREATE POLICY "Authenticated users can insert poc_realtime records" ON public.poc_realtime
--     AS PERMISSIVE FOR INSERT TO public WITH CHECK (((SELECT auth.role()) = 'authenticated'::text));
-- 再実行: DROP POLICY IF EXISTS → CREATE POLICY なので、2 回適用しても成功する。
-- auth.uid() は (SELECT auth.uid()) と書く（行ごとの再評価を避ける。20260310000003 と同じ方針）。
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. carts_detail: INSERT はログイン済み本人の明細だけ
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "Insert policy for carts_detail" ON public.carts_detail;

CREATE POLICY "Insert policy for carts_detail"
  ON public.carts_detail
  AS PERMISSIVE
  FOR INSERT
  TO authenticated
  WITH CHECK (((SELECT auth.uid()) = user_id));

-- ---------------------------------------------------------------------------
-- 2. poc_realtime: INSERT はログイン済み本人の行だけ
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "Authenticated users can insert poc_realtime records" ON public.poc_realtime;

CREATE POLICY "Authenticated users can insert poc_realtime records"
  ON public.poc_realtime
  AS PERMISSIVE
  FOR INSERT
  TO authenticated
  WITH CHECK (((SELECT auth.uid()) = user_id));

-- ---------------------------------------------------------------------------
-- 3. 検証（違えば例外にして、適用を止める）
-- ---------------------------------------------------------------------------
DO $do$
DECLARE
  v_table  text;
  v_policy text;
BEGIN
  FOREACH v_table IN ARRAY ARRAY['carts_detail', 'poc_realtime'] LOOP
    v_policy := CASE v_table
      WHEN 'carts_detail' THEN 'Insert policy for carts_detail'
      ELSE 'Authenticated users can insert poc_realtime records'
    END;

    -- RLS は有効
    IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = format('public.%I', v_table)::regclass) THEN
      RAISE EXCEPTION '%: RLS が無効です', v_table;
    END IF;

    -- INSERT（または ALL）のポリシーはちょうど 1 つ（名前の違う緩いポリシーが別にあれば、ここで止まる）
    IF (SELECT count(*) FROM pg_policies p
         WHERE p.schemaname = 'public' AND p.tablename = v_table AND p.cmd IN ('INSERT', 'ALL')) <> 1 THEN
      RAISE EXCEPTION '%: INSERT（または ALL）のポリシーがちょうど 1 つではありません', v_table;
    END IF;

    -- そのポリシーは、名前・roles・条件が想定どおり
    IF NOT EXISTS (
      SELECT 1 FROM pg_policies p
       WHERE p.schemaname = 'public' AND p.tablename = v_table AND p.cmd = 'INSERT'
         AND p.policyname = v_policy
         AND p.roles = ARRAY['authenticated']::name[]
         AND p.with_check = '(( SELECT auth.uid() AS uid) = user_id)'
    ) THEN
      RAISE EXCEPTION '%: INSERT のポリシーが % （TO authenticated・本人の行のみ）ではありません', v_table, v_policy;
    END IF;
  END LOOP;

  -- poc_realtime に UPDATE・DELETE・ALL のポリシーが無い（書き換え・削除の経路を増やさない）
  IF EXISTS (
    SELECT 1 FROM pg_policies p
     WHERE p.schemaname = 'public' AND p.tablename = 'poc_realtime'
       AND p.cmd IN ('UPDATE', 'DELETE', 'ALL')
  ) THEN
    RAISE EXCEPTION 'poc_realtime: UPDATE・DELETE・ALL のポリシーがあります';
  END IF;
END
$do$;
