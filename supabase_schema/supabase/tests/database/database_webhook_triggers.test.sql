-- Issue #1188: Database Webhook をマイグレーションで定義したトリガーのテスト
--
-- 実行（ローカルの Supabase で）:
--   cd supabase_schema && npx supabase test db
--
-- ローカル DB のトランザクション内で完結し、最後に rollback する（データは残らない）。
-- マイグレーション 20261031120000_define_database_webhook_triggers.sql 適用後に通る。
--
-- 本物の orders / pre_signup_users に行を入れると FK や NOT NULL が多いため、
-- 振る舞い（URL・ヘッダー・ペイロード）は一時テーブルに同じトリガー関数を付けて確かめる。
-- 本物のテーブルのトリガー定義は、pg_trigger を見て確かめる。
-- Vault のシークレットはこのトランザクション内でだけ差し替える（rollback で元に戻る）。
-- 必要な権限: postgres（supabase test db の既定）。
begin;

create extension if not exists pgtap with schema extensions;

select plan(13);

-- ---------------------------------------------------------------------------
-- 1. 本物のテーブルのトリガー定義
-- ---------------------------------------------------------------------------
select matches(
  (select pg_get_triggerdef(oid) from pg_trigger
    where tgrelid = 'public.orders'::regclass
      and tgname = 'trg_orders_update_push_notify'),
  'AFTER UPDATE ON public\.orders FOR EACH ROW EXECUTE FUNCTION (public\.)?invoke_edge_function_webhook\(''pushNotify''\)',
  'orders の UPDATE（のみ）で pushNotify を呼ぶ'
);

select matches(
  (select pg_get_triggerdef(oid) from pg_trigger
    where tgrelid = 'public.pre_signup_users'::regclass
      and tgname = 'trg_pre_signup_users_insert_send_mail'),
  'AFTER INSERT ON public\.pre_signup_users FOR EACH ROW EXECUTE FUNCTION (public\.)?invoke_edge_function_webhook\(''sendMailRegisterUser''\)',
  'pre_signup_users の INSERT（のみ）で sendMailRegisterUser を呼ぶ'
);

select is(
  (select count(*)::int from pg_trigger
    where tgfoid = to_regproc('supabase_functions.http_request')
      and not tgisinternal
      and tgrelid in ('public.orders'::regclass, 'public.pre_signup_users'::regclass)),
  0,
  'ダッシュボード由来の http_request トリガーが残っていない（二重発火しない）'
);

select ok(
  not has_function_privilege('anon', 'public.invoke_edge_function_webhook()', 'EXECUTE')
  and not has_function_privilege('authenticated', 'public.invoke_edge_function_webhook()', 'EXECUTE'),
  'トリガー関数は anon / authenticated から実行できない'
);

-- ---------------------------------------------------------------------------
-- 2. 振る舞い（一時テーブルに同じトリガー関数を付ける）
-- ---------------------------------------------------------------------------
create temp table webhook_probe (id int primary key, v text);

create trigger probe_update
  after update on webhook_probe
  for each row execute function public.invoke_edge_function_webhook('pushNotify');

create trigger probe_insert
  after insert on webhook_probe
  for each row execute function public.invoke_edge_function_webhook('sendMailRegisterUser');

-- このトランザクション内だけ Vault を空にする（rollback で元に戻る）
delete from vault.secrets where name in ('supabase_url', 'service_role_key');

create temp table queue_before as
  select count(*)::int as n from net.http_request_queue;

-- net.http_request_queue.body は、pg_net の版によって型が違うことがある（jsonb の版と、bytea の版）。
-- どちらでも、直近に登録された呼び出しのペイロードを jsonb で読めるようにする。
-- 型を実行時に調べるため、動的 SQL にしている（静的に書くと、片方の版では解析で落ちる）。
create function pg_temp.last_queued_body() returns jsonb
language plpgsql as $f$
declare
  v_type text;
  v_body jsonb;
begin
  select data_type into v_type
    from information_schema.columns
   where table_schema = 'net'
     and table_name = 'http_request_queue'
     and column_name = 'body';

  -- 列が見つからない（権限・スキーマの違い）ときは、原因が分かるように、ここで落とす
  if v_type is null then
    raise exception 'net.http_request_queue.body の型を取得できません';
  end if;

  if v_type = 'bytea' then
    execute 'select convert_from(body, ''utf8'')::jsonb from net.http_request_queue order by id desc limit 1'
      into v_body;
  else
    execute 'select body::jsonb from net.http_request_queue order by id desc limit 1'
      into v_body;
  end if;
  return v_body;
end;
$f$;

-- 2-1. Vault が未登録: 本体の更新は成功し、呼び出しは見送られる（WARNING がログに出る）
select lives_ok(
  $$insert into webhook_probe values (1, 'a')$$,
  'Vault が未登録でも本体の INSERT は失敗しない'
);

select is(
  (select count(*)::int from net.http_request_queue) - (select n from queue_before),
  0,
  'Vault が未登録なら Edge Function の呼び出しは登録されない'
);

-- 2-2. Vault 登録済み
do $$
begin
  perform vault.create_secret('https://example-project.supabase.co/', 'supabase_url');
  perform vault.create_secret('test-service-role-value', 'service_role_key');
end;
$$;

create temp table queue_before2 as
  select count(*)::int as n from net.http_request_queue;

insert into webhook_probe values (2, 'b');

select is(
  (select count(*)::int from net.http_request_queue) - (select n from queue_before2),
  1,
  'INSERT 1 回につき、呼び出しは 1 回だけ登録される'
);

select is(
  (select url from net.http_request_queue order by id desc limit 1),
  'https://example-project.supabase.co/functions/v1/sendMailRegisterUser',
  'URL は supabase_url（末尾の / は除く）+ /functions/v1/<関数名>'
);

select is(
  (select headers ->> 'Authorization' from net.http_request_queue order by id desc limit 1),
  'Bearer test-service-role-value',
  'Authorization ヘッダーに Vault の service_role_key が入る'
);

select is(
  (select (b ->> 'type') || '/' || (b ->> 'table') || '/' || (b -> 'old_record')::text
     from (select pg_temp.last_queued_body() as b) q),
  'INSERT/webhook_probe/null',
  'INSERT のペイロードは Database Webhook と同じ形（type / table / old_record は null）'
);

update webhook_probe set v = 'c' where id = 2;

select is(
  (select url from net.http_request_queue order by id desc limit 1),
  'https://example-project.supabase.co/functions/v1/pushNotify',
  'UPDATE は pushNotify の URL を呼ぶ'
);

select is(
  (select b -> 'old_record' ->> 'v' || '>' || (b -> 'record' ->> 'v')
     from (select pg_temp.last_queued_body() as b) q),
  'b>c',
  'UPDATE のペイロードに old_record（更新前）と record（更新後）が入る'
);

-- 2-3. Edge Function 名が不正ならトリガー定義の誤りとして落とす
create temp table webhook_probe_bad (id int primary key);
create trigger probe_bad
  after insert on webhook_probe_bad
  for each row execute function public.invoke_edge_function_webhook('../evil');

select throws_like(
  $$insert into webhook_probe_bad values (1)$$,
  '%Edge Function 名が不正です%',
  'Edge Function 名に英数字・_・- 以外は使えない'
);

select * from finish();

rollback;
