-- Issue #977 / #978: INSERT ポリシーが任意の user_id を許していたため、本人の行だけに限定する。
--
-- #977 carts
--   「全ユーザーがカートに追加可能」が `TO authenticated, anon WITH CHECK (true)` だった。
--   anon は「ログインしていない呼び出し」で、アプリに埋め込まれた公開の匿名キーだけで
--   REST（/rest/v1/carts）から呼べる。そのため他人の user_id でカートを作れた。
--   アプリは匿名サインインを使わず、カートは常にログイン済み本人の user_id で upsert する
--   （lib/data/repository/cart.dart の upsertCart）ため、anon を外して本人の行に限定しても
--   正規の利用は変わらない。
--
-- #978 star_usage
--   「authenticated user insert star_usage」が `WITH CHECK (true)` だった。
--   アプリは star_usage へ直接 INSERT せず、RPC use_star_points（SECURITY INVOKER）が
--   呼び出し本人の user_id で INSERT する。RPC 経由で他人の ID を指定しても、
--   star_aggregations の RLS により残高が 0 に見えて失敗するため残高には影響しなかったが、
--   REST（/rest/v1/star_usage）への直接 INSERT で他人の利用履歴を偽造できた。
--   正規の経路は常に本人の user_id を渡すため、本人の行に限定しても影響しない。
--   （user_id が NULL の行は ON DELETE SET NULL で生じる既存の行だけで、新規 INSERT は拒否される）
--
-- 既存の行は変更しない。新規の INSERT だけに効く。
-- auth.uid() は (SELECT auth.uid()) と書く（行ごとの再評価を避ける。20260310000003 と同じ方針）。

-- carts: INSERT はログイン済み本人のカートだけ
DROP POLICY IF EXISTS "全ユーザーがカートに追加可能" ON public.carts;

CREATE POLICY "ユーザーは自分のカートのみ作成可能"
  ON public.carts
  AS PERMISSIVE
  FOR INSERT
  TO authenticated
  WITH CHECK (((SELECT auth.uid()) = user_id));

-- star_usage: INSERT はログイン済み本人の履歴だけ
DROP POLICY IF EXISTS "authenticated user insert star_usage" ON public.star_usage;

CREATE POLICY "ユーザーは自分のスター利用履歴のみ作成可能"
  ON public.star_usage
  AS PERMISSIVE
  FOR INSERT
  TO authenticated
  WITH CHECK (((SELECT auth.uid()) = user_id));
