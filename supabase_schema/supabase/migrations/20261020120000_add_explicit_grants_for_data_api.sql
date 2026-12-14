-- 2026-10-30 以降、既存プロジェクトでも public スキーマの新規テーブルに
-- Data API 用の自動 GRANT が付かなくなる (https://github.com/orgs/supabase/discussions/45329)。
-- マイグレーションを最初から流し直す場合 (新規プロジェクト・preview branch・supabase db reset) に
-- アクセス不能になるテーブルへ、明示的に GRANT を付与する。
-- 既存の本番テーブルは現在の GRANT のまま。GRANT は冪等なので再適用しても問題ない。

-- stores / prefectures: アプリは参照のみ (RLS も read_only ポリシー)
GRANT SELECT ON public.prefectures TO anon;
GRANT SELECT ON public.prefectures TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.prefectures TO service_role;

GRANT SELECT ON public.stores TO anon;
GRANT SELECT ON public.stores TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.stores TO service_role;

-- email_check_rate_limits: service_role のみアクセス可 (Flutter / PostgREST からは参照不可)
GRANT SELECT, INSERT, UPDATE, DELETE ON public.email_check_rate_limits TO service_role;
