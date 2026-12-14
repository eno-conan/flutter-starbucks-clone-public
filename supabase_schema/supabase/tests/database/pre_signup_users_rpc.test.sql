-- Issue #1094: get_pre_signup_user_by_token RPC のテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261024120000_add_rpc_get_pre_signup_user_by_token.sql 以降で通る
-- （20261024120100 適用後も通る）。
begin;

create extension if not exists pgtap with schema extensions;

select plan(19);

-- テストデータ（postgres で投入する。created_at / expires_at は BEFORE INSERT トリガーが上書きするので、
-- 期限切れの行は INSERT 後に UPDATE して作る。UPDATE にはトリガーが無い）
insert into public.pre_signup_users (token, email, expires_at)
values
  (repeat('a', 32), 'valid-token@example.test', now()),
  (repeat('b', 32), 'expired-token@example.test', now());

update public.pre_signup_users
   set expires_at = now() - interval '1 minute'
 where token = repeat('b', 32);

-- ---------------------------------------------------------------------------
-- 1. 未ログイン（anon）で呼べて、有効なトークンだけ email が取れる
-- ---------------------------------------------------------------------------
set local role anon;

select is(
  (select email from public.get_pre_signup_user_by_token(repeat('a', 32))),
  'valid-token@example.test',
  'anon: 有効なトークンから email が取れる'
);

select is(
  (select count(*)::int from public.get_pre_signup_user_by_token(repeat('a', 32))),
  1,
  'anon: 有効なトークンは 1 行を返す'
);

select is(
  (select count(*)::int from public.get_pre_signup_user_by_token(repeat('b', 32))),
  0,
  'anon: 期限切れのトークンは 0 行'
);

select is(
  (select count(*)::int from public.get_pre_signup_user_by_token(repeat('c', 32))),
  0,
  'anon: 存在しないトークンは 0 行'
);

reset role;

-- ---------------------------------------------------------------------------
-- 1b. M1 の先行 REVOKE: anon は UPDATE / DELETE / TRUNCATE できない
-- ---------------------------------------------------------------------------
set local role anon;

select throws_ok(
  $$ update public.pre_signup_users set email = 'x@example.test' $$,
  '42501', null, 'anon は UPDATE できない'
);
select throws_ok(
  $$ delete from public.pre_signup_users $$,
  '42501', null, 'anon は DELETE できない'
);
select throws_ok(
  $$ truncate public.pre_signup_users $$,
  '42501', null, 'anon は TRUNCATE できない'
);

reset role;

-- ---------------------------------------------------------------------------
-- 2. 関数の定義（返す列・SECURITY DEFINER・search_path）
-- ---------------------------------------------------------------------------
select is(
  pg_get_function_result('public.get_pre_signup_user_by_token(text)'::regprocedure),
  'TABLE(email text, expires_at timestamp with time zone)',
  '戻り列は email, expires_at だけ（id / token / created_at を返さない）'
);

select is(
  (select prosecdef from pg_proc
    where oid = 'public.get_pre_signup_user_by_token(text)'::regprocedure),
  true,
  '関数は SECURITY DEFINER'
);

select ok(
  (select exists (
     select 1
       from pg_proc p, unnest(p.proconfig) as c
      where p.oid = 'public.get_pre_signup_user_by_token(text)'::regprocedure
        and c like 'search_path=%'
   )),
  '関数に search_path が固定されている'
);

-- ---------------------------------------------------------------------------
-- 3. 実行権限（anon / authenticated は可、PUBLIC は不可）
-- ---------------------------------------------------------------------------
select ok(
  has_function_privilege('anon', 'public.get_pre_signup_user_by_token(text)', 'EXECUTE'),
  'anon は EXECUTE できる'
);

select ok(
  has_function_privilege('authenticated', 'public.get_pre_signup_user_by_token(text)', 'EXECUTE'),
  'authenticated は EXECUTE できる'
);

select ok(
  not exists (
    select 1
      from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) as a
     where p.oid = 'public.get_pre_signup_user_by_token(text)'::regprocedure
       and a.grantee = 0
       and a.privilege_type = 'EXECUTE'
  ),
  'PUBLIC には EXECUTE がない'
);

-- ---------------------------------------------------------------------------
-- 4. トリガー: クライアント指定の created_at / expires_at を無効化する
-- ---------------------------------------------------------------------------
insert into public.pre_signup_users (token, email, created_at, expires_at)
values (repeat('d', 32), 'future-created@example.test', '2099-01-01', '2099-01-01');

select ok(
  (select created_at between now() - interval '1 minute' and now() + interval '1 minute'
     from public.pre_signup_users where token = repeat('d', 32)),
  'created_at を 2099 年で指定して INSERT しても、created_at は now() 付近になる'
);

select ok(
  (select expires_at between now() + interval '29 minutes' and now() + interval '31 minutes'
     from public.pre_signup_users where token = repeat('d', 32)),
  'expires_at は約 now() + 30 分になる'
);

select ok(
  (select exists (
     select 1
       from pg_proc p, unnest(p.proconfig) as c
      where p.oid = 'public.set_expires_at()'::regprocedure
        and c like 'search_path=%'
   )),
  'トリガー関数に search_path が固定されている'
);

-- ---------------------------------------------------------------------------
-- 5. トリガー修正前に仕込まれた異常行（トリガーを一時的に無効化して再現）
-- ---------------------------------------------------------------------------
alter table public.pre_signup_users disable trigger set_pre_signup_users_expires_at;

insert into public.pre_signup_users (token, email, created_at, expires_at)
values
  (repeat('e', 32), 'abnormal-future@example.test', now() + interval '100 years', now() + interval '100 years' + interval '30 minutes'),
  (repeat('f', 32), 'abnormal-long@example.test', now(), now() + interval '1 day');

alter table public.pre_signup_users enable trigger set_pre_signup_users_expires_at;

set local role anon;

select is(
  (select count(*)::int from public.get_pre_signup_user_by_token(repeat('e', 32))),
  0,
  'anon: created_at が未来の行は RPC で 0 行'
);

select is(
  (select count(*)::int from public.get_pre_signup_user_by_token(repeat('f', 32))),
  0,
  'anon: 期限が created_at + 30 分より長い行は RPC で 0 行'
);

reset role;

-- 20261024120000 の DELETE と同じ条件で異常行だけが対象になる
with deleted as (
  delete from public.pre_signup_users
   where created_at > now() + interval '1 minute'
      or expires_at > created_at + interval '31 minutes'
  returning token
)
select is(
  (select array_agg(token order by token) from deleted),
  array[repeat('e', 32), repeat('f', 32)],
  '異常行（未来日付・長期限）の e と f だけが DELETE の対象になる'
);

select * from finish();

rollback;
