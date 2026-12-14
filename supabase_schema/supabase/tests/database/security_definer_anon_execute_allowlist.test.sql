-- Issue #1378（#1239 の候補 4）: SECURITY DEFINER 関数に、anon の EXECUTE が残っていないかを横断して検査する
--
-- 背景:
--   Supabase の既定で、新しく作った関数には anon・PUBLIC の EXECUTE が付く。
--   このため、関数を作るたびに個別の REVOKE が必要で、忘れると anon から呼べてしまう
--   （#1226 の archive_old_orders、#1373 のカート RPC が、その例）。
--   関数ごとの権限テストはあるが、新しい関数での REVOKE の忘れを、横断して検出する仕組みが無かった。
--
-- 検査:
--   public の SECURITY DEFINER 関数（トリガー関数と、拡張が所有する関数を除く）のうち、
--   anon が EXECUTE できるもの（PUBLIC 経由も含む）が、下の許可リストと完全に一致すること。
--   許可リストに無い関数が増えたら、このテストが落ちる。
--
-- 落ちたとき:
--   - 公開するつもりが無い関数 → マイグレーションで REVOKE ALL ... FROM PUBLIC, anon を足す
--     （例: 20261203100000_restrict_cart_read_rpcs_to_own_user.sql）。
--   - 未ログインで使う公開の情報で、anon に開けてよい関数 → 下の許可リストに、理由つきで足す。
--   - 許可リストの関数を消した・anon から外した → 許可リストからも外す。
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
begin;

create extension if not exists pgtap with schema extensions;

select plan(3);

-- anon が EXECUTE できる、public の SECURITY DEFINER 関数（トリガー関数と拡張の関数を除く）
create temp view anon_executable_security_definer_functions as
select p.proname::text as proname
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.prosecdef
   and p.prorettype <> 'trigger'::regtype
   and not exists (
     select 1
       from pg_depend d
      where d.classid = 'pg_proc'::regclass
        and d.objid = p.oid
        and d.deptype = 'e'
   )
   and has_function_privilege('anon', p.oid, 'EXECUTE');

-- ---------------------------------------------------------------------------
-- 1. 許可リストと完全に一致する
-- ---------------------------------------------------------------------------
select set_eq(
  $$ select proname from anon_executable_security_definer_functions $$,
  array[
    -- 商品の公開情報（未ログインでも、商品一覧・商品の詳細を見せる）
    'get_product_by_id',
    'get_products_with_sizes_and_categories',
    -- 店舗の待ち時間の集計値（スタッフ数・準備中の件数）。個人情報を含まない
    'get_store_wait_times',
    -- 本登録の画面が、アカウントができる前（未ログイン）に、トークンから登録用のメールアドレスを引く（#1094）。
    -- 返すのは、有効期限内のトークンに対応する email と expires_at だけ。トークンは推測できない値（62 文字 × 32 桁）
    'get_pre_signup_user_by_token'
  ]::text[],
  'anon が EXECUTE できる SECURITY DEFINER 関数が、許可リストと一致する（増えたら REVOKE を足すか、理由つきで許可リストに足す）'
);

-- ---------------------------------------------------------------------------
-- 2. 検査自体が機能する: anon に EXECUTE が付いた SECURITY DEFINER 関数を作ると、検出される
--    （検査の条件が壊れて、何も検出しなくなったときに気づけるようにする）
-- ---------------------------------------------------------------------------
create function public.zz_security_definer_probe_1378()
  returns integer
  language sql
  security definer
  set search_path to 'public'
as $$ select 1 $$;

grant execute on function public.zz_security_definer_probe_1378() to anon;

select ok(
  exists (
    select 1 from anon_executable_security_definer_functions
     where proname = 'zz_security_definer_probe_1378'
  ),
  'anon に EXECUTE が付いた SECURITY DEFINER 関数は、検査で検出される'
);

-- ---------------------------------------------------------------------------
-- 3. PUBLIC・anon から REVOKE すると、検出されなくなる
-- ---------------------------------------------------------------------------
revoke all on function public.zz_security_definer_probe_1378() from public, anon;

select ok(
  not exists (
    select 1 from anon_executable_security_definer_functions
     where proname = 'zz_security_definer_probe_1378'
  ),
  'PUBLIC・anon から REVOKE した関数は、検出されない'
);

select * from finish();

rollback;
