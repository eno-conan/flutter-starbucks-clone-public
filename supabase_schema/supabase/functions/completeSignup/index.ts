// 本登録（Issue #1145 / #1096）
//
// エンドポイント: POST /functions/v1/completeSignup（verify_jwt = false。未ログインの利用者が呼ぶ）
// リクエスト:    {
//                  "token": string, "password": string,
//                  "profile"?: { birthday, sex, teleNum, postalCode, prefectureId, address1?, address2? },
//                  "mailSettings"?: { isSendRelatedRewards, isSendAdvanceProductAnnounce, isHtmlMail }
//                }
//                profile と mailSettings は 2 つとも指定するか、2 つとも省略する。
//                省略するのは旧アプリ（token と password だけを送り、会員情報はクライアントが保存する）。
// レスポンス:
//   201 { "status": "created", "memberSaved": boolean }  memberSaved: 会員情報をサーバーが保存したか
//   400 { "error": "Invalid request" }          形式不正（パスワード要件・会員情報の検証を含む）
//   405 Method not allowed
//   409 { "error": "Email already registered" }
//   410 { "error": "Invalid or expired token" } 無効・期限切れ・不明を区別しない
//   500 { "error": "Server misconfigured" | "Internal server error" }
//
// 仮登録トークンを検証してから、service_role でアカウントを作る。
// クライアントから Supabase Auth の signUp を直接呼べなくする（auth.email.enable_signup = false）ことで、
// 仮登録メールを受け取っていない人が、任意のメールアドレスで先取り登録するのを防ぐ。
// メールアドレスはトークンの行から取り、クライアントの指定は受け付けない。
//
// 会員情報（profile / mailSettings）を受け取ったときは、アカウント作成の直後にサーバーで保存する。
// 保存に失敗したらアカウントを削除して（user_profile_details / user_mail_settings は
// auth.users の削除に連動して消える）500 を返す。このときトークンは消さないので、
// 同じ URL で登録をやり直せる。user_id はサーバーが作ったアカウントの ID で、クライアントの指定は受け付けない。
//
// 登録後は pre_signup_users の行を削除する（トークンの使い捨て）。削除に失敗しても、
// 同じメールでは createUser が email_exists になるため、トークンは再利用できない。
//
// 必要な環境変数（Edge Function に自動提供される）:
//   SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY
//
// ログはメール・トークン・パスワード・リクエスト本文の生の値を出さない。

import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2.118.0';

import { isEmailExists, isUsable, type MemberInfo, parseRequest } from './contract.ts';

function log(event: Record<string, unknown>): void {
  console.log(JSON.stringify({ fn: 'completeSignup', ...event }));
}

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

Deno.serve(async (req) => {
  const requestId = crypto.randomUUID();

  if (req.method !== 'POST') {
    return new Response('Method not allowed', { status: 405 });
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceRoleKey) {
    log({ requestId, outcome: 'server_misconfigured' });
    return json({ error: 'Server misconfigured' }, 500);
  }

  const body = await req.json().catch(() => null);
  const parsed = parseRequest(body);
  if (!parsed.ok) {
    log({ requestId, outcome: 'invalid_request' });
    return json({ error: 'Invalid request' }, 400);
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  // ① トークンの検証（期限内の行だけを使う。無効・期限切れ・不明は区別しない）
  const { data: row, error: selectError } = await supabase
    .from('pre_signup_users')
    .select('email, expires_at')
    .eq('token', parsed.token)
    .maybeSingle();
  if (selectError) {
    log({ requestId, outcome: 'select_error', code: selectError.code ?? null });
    return json({ error: 'Internal server error' }, 500);
  }
  if (!row || !isUsable(row.expires_at)) {
    log({ requestId, outcome: 'invalid_token' });
    return json({ error: 'Invalid or expired token' }, 410);
  }

  // ② アカウント作成（メール確認済みとして作る。確認はトークンのメール受信で済んでいる）
  const { data: created, error: createError } = await supabase.auth.admin.createUser({
    email: row.email,
    password: parsed.password,
    email_confirm: true,
  });
  if (createError) {
    if (isEmailExists(createError.code)) {
      log({ requestId, outcome: 'already_registered' });
      return json({ error: 'Email already registered' }, 409);
    }
    log({ requestId, outcome: 'create_user_error', code: createError.code ?? null });
    return json({ error: 'Internal server error' }, 500);
  }

  // ②' 会員情報の保存。失敗したらアカウントを削除し、トークンを残して再試行できるようにする
  if (parsed.member) {
    const userId = created.user?.id;
    const saveCode = userId
      ? await saveMember(supabase, userId, parsed.member)
      : 'no_user_id';
    if (saveCode !== null) {
      log({ requestId, outcome: 'save_member_error', code: saveCode });
      if (userId) {
        const rollbackCode = await rollbackAccount(supabase, userId);
        if (rollbackCode !== null) {
          // アカウントだけが残る。再試行は 409 になるので、ログから手で復旧する
          log({ requestId, outcome: 'rollback_error', code: rollbackCode });
        }
      }
      return json({ error: 'Internal server error' }, 500);
    }
  }

  // ③ トークンの使い捨て
  const { error: deleteError } = await supabase
    .from('pre_signup_users')
    .delete()
    .eq('token', parsed.token);
  if (deleteError) {
    log({ requestId, outcome: 'delete_error', code: deleteError.code ?? null });
  }

  log({ requestId, outcome: 'created', memberSaved: parsed.member !== undefined });
  return json({ status: 'created', memberSaved: parsed.member !== undefined }, 201);
});

/**
 * 会員情報を保存する。成功は null、失敗はエラーコード（コードだけ。値はログに出さない）。
 * 想定外の例外でも、呼び出し側が巻き戻せるよう、例外は投げずにコードで返す。
 */
async function saveMember(
  supabase: SupabaseClient,
  userId: string,
  member: MemberInfo,
): Promise<string | null> {
  try {
    const { error: profileError } = await supabase
      .from('user_profile_details')
      .insert({ user_id: userId, ...member.profile });
    if (profileError) {
      return `profile:${profileError.code ?? 'unknown'}`;
    }
    const { error: mailError } = await supabase
      .from('user_mail_settings')
      .insert({ user_id: userId, ...member.mailSettings });
    if (mailError) {
      return `mail_settings:${mailError.code ?? 'unknown'}`;
    }
    return null;
  } catch {
    return 'exception';
  }
}

/**
 * 作成したアカウントを削除する（user_profile_details / user_mail_settings は auth.users の
 * 削除に連動して消える）。成功は null、失敗はエラーコード。例外は投げない。
 */
async function rollbackAccount(
  supabase: SupabaseClient,
  userId: string,
): Promise<string | null> {
  try {
    const { error } = await supabase.auth.admin.deleteUser(userId);
    return error ? (error.code ?? 'unknown') : null;
  } catch {
    return 'exception';
  }
}
