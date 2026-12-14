-- security レビュー M2: store_profiles の書き込み系の権限を anon / authenticated から外す。
-- 関連: https://github.com/eno-conan/flutter-starbucks-clone/issues/1205（同じレビューの M1。管理者の MFA）
--
-- 変更前の問題
--   store_profiles は「この user_id はこの店舗の店舗アカウント」を表す。この行があると、
--   orders の閲覧・更新と RPC get_store_order_list の対象になるため、
--   書き込めることは店舗権限の付与そのものになる。
--   今は RLS が有効で、ポリシーは SELECT だけ（20260310000003 の「店舗は自分の情報のみ閲覧可能」）
--   なので、書き込みは RLS で拒否されている。しかし作成時（20250320232414）に
--   anon / authenticated へ delete / insert / references / trigger / truncate / update の GRANT が
--   付いたままで、将来 INSERT や ALL のポリシーを足すと、REST（/rest/v1/store_profiles）から
--   利用者が自分を店舗として登録できてしまう。TRUNCATE は RLS の対象外でもある。
--   多層防御として、権限そのものを外す。
--
-- 正規の経路に影響しない理由
--   書き込む経路は、service_role の Edge Function createStoreAccount と、手作業の SQL（postgres）だけ。
--   アプリ（lib/）と他の Edge Function は store_profiles に書かない。
--   アプリが使うのは authenticated による自分の行の SELECT（store_account_provider.dart）なので、
--   SELECT は外さない。service_role と postgres の権限は変えない。
--   ローカル DB の seed.sql は postgres で実行されるため影響しない。
--   anon の SELECT は今回の範囲外で、変えない。
--
-- 既存の行は変更しない。新しい GRANT も足さない。RLS とポリシーも変えない。
-- REVOKE は繰り返し実行しても安全。
-- テーブルへの REVOKE は、同じ種類の列単位の権限も各列から外す（PostgreSQL 16 で実測）。
--
-- 緊急時の戻し方（必要な権限だけを戻す。全部を戻すと、この問題が再発する）:
--   GRANT <必要な権限> ON TABLE public.store_profiles TO <anon | authenticated>;
--   戻す前に、なぜ必要かを Issue に残す。service_role と postgres は REVOKE の対象外なので戻す必要が無い。

REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON TABLE public.store_profiles
  FROM anon, authenticated;
