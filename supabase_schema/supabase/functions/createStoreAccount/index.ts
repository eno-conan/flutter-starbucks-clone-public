// 店舗アカウント作成
//
// エンドポイント: POST /functions/v1/createStoreAccount（verify_jwt = true。ログイン済みの管理者だけが呼ぶ）
// ヘッダー:      Authorization: Bearer <ログイン中の access token>
// リクエスト:    { "email": string, "storeNumber": string, "password": string, "confirmDuplicate"?: boolean }
// レスポンス（本文はすべて JSON）:
//   201 { "status": "created" }
//   400 { "error": "Invalid request" | "Unknown store" }
//   401 { "error": "Unauthorized" }               トークンが無い・無効
//   403 { "error": "Forbidden" }                  管理者（app_metadata.role = 'store_admin'）でない
//   403 { "error": "MFA required" }               管理者だが MFA 未完了（JWT の aal が aal2 でない）
//   405 { "error": "Method not allowed" }
//   409 { "error": "Store already has account" | "Email already exists" }
//   429 { "error": "Too many requests" }          Retry-After 付き
//   500 { "error": "Server misconfigured" | "Internal error" }
//   503 { "error": "Service unavailable" }        依存先（Auth・レート制限 RPC）の障害
//
// 管理者が、メール・店舗番号・初期パスワードで店舗アカウント（auth ユーザー + store_profiles の行）を作る。
// 呼び出し元はトークンを auth.getUser で検証し、app_metadata.role で権限を判定する
// （JWT の claim は自分で読まない）。さらに auth.getClaims（署名検証済み）の aal が aal2 のときだけ通す。
// この関数で作るユーザーに app_metadata は付けない（管理者は作れない）。
// store_profiles の insert に失敗したら、作ったユーザーを削除して巻き戻す。
// 'Store already has account' (409) は事前確認（confirmDuplicate が true でないとき）だけが返す。
// insert の 23505 は user_id の重複で、新規ユーザーでは起きないため、他の失敗と同じ 500 にする。
//
// 必要な環境変数（Edge Function に自動提供される）:
//   SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY
//
// ログはメール・利用者 ID・店舗番号・パスワード・トークンを出さない。

import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2.118.0';

import {
  classifyCreateUserError,
  classifyInsertError,
  isAal2,
  isStoreAdmin,
  parseRequest,
} from './contract.ts';

/** 管理者 1 人あたりの作成上限（1 時間 20 件） */
const RATE_LIMIT_MAX = 20;
const RATE_LIMIT_WINDOW_SECONDS = 3600;

function log(event: Record<string, unknown>): void {
  console.log(JSON.stringify({ fn: 'createStoreAccount', ...event }));
}

function json(body: unknown, status: number, extra?: HeadersInit): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', ...extra },
  });
}

async function sha256Hex(input: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(input));
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

Deno.serve(async (req) => {
  const requestId = crypto.randomUUID();

  if (req.method !== 'POST') {
    return json({ error: 'Method not allowed' }, 405);
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceRoleKey) {
    log({ requestId, outcome: 'server_misconfigured' });
    return json({ error: 'Server misconfigured' }, 500);
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  // ① 認証（トークンを Auth サーバーで検証する。claim は自分で解読しない）
  const match = /^bearer\s+(.+)$/i.exec(req.headers.get('Authorization') ?? '');
  if (!match) {
    log({ requestId, outcome: 'unauthorized' });
    return json({ error: 'Unauthorized' }, 401);
  }
  let user;
  try {
    const { data, error } = await supabase.auth.getUser(match[1].trim());
    if (error || !data.user) {
      log({ requestId, outcome: 'unauthorized' });
      return json({ error: 'Unauthorized' }, 401);
    }
    user = data.user;
  } catch {
    log({ requestId, outcome: 'auth_unavailable' });
    return json({ error: 'Service unavailable' }, 503);
  }

  // ② 認可
  if (!isStoreAdmin(user)) {
    log({ requestId, outcome: 'forbidden' });
    return json({ error: 'Forbidden' }, 403);
  }

  // ②-2 MFA 済み（aal2）のセッションだけ通す。パスワードだけ（aal1）のセッションは通さない。
  // 画面で促すだけでは防御にならないので、ここで確かめる。getClaims は署名を検証した claim を返す。
  try {
    const { data, error } = await supabase.auth.getClaims(match[1].trim());
    if (error || !data) {
      log({ requestId, outcome: 'unauthorized' });
      return json({ error: 'Unauthorized' }, 401);
    }
    if (!isAal2(data.claims)) {
      log({ requestId, outcome: 'mfa_required' });
      return json({ error: 'MFA required' }, 403);
    }
  } catch {
    log({ requestId, outcome: 'auth_unavailable' });
    return json({ error: 'Service unavailable' }, 503);
  }

  // ③ レート制限（失敗したら通さない: fail-closed）
  try {
    const { data, error } = await supabase.rpc('consume_rate_limit', {
      p_key: await sha256Hex(`createStoreAccount:admin:${user.id}`),
      p_max: RATE_LIMIT_MAX,
      p_window_seconds: RATE_LIMIT_WINDOW_SECONDS,
    });
    if (error || typeof data !== 'boolean') {
      log({ requestId, outcome: 'rate_limit_error', code: error?.code ?? null });
      return json({ error: 'Service unavailable' }, 503);
    }
    if (!data) {
      log({ requestId, outcome: 'rate_limited' });
      return json({ error: 'Too many requests' }, 429, {
        'Retry-After': String(RATE_LIMIT_WINDOW_SECONDS),
      });
    }
  } catch {
    log({ requestId, outcome: 'rate_limit_error', code: 'exception' });
    return json({ error: 'Service unavailable' }, 503);
  }

  // ④ 入力検証
  const body = await req.json().catch(() => null);
  const parsed = parseRequest(body);
  if (!parsed.ok) {
    log({ requestId, outcome: 'invalid_request' });
    return json({ error: 'Invalid request' }, 400);
  }

  try {
    // ⑤ 店舗の存在確認（ユーザーを作る前に確かめる）
    const { data: store, error: storeError } = await supabase
      .from('stores')
      .select('store_number')
      .eq('store_number', parsed.storeNumber)
      .maybeSingle();
    if (storeError) {
      log({ requestId, outcome: 'store_lookup_error', code: storeError.code ?? null });
      return json({ error: 'Internal error' }, 500);
    }
    if (!store) {
      log({ requestId, outcome: 'unknown_store' });
      return json({ error: 'Unknown store' }, 400);
    }

    // ⑥ 既にアカウントがある店舗は、確認済み（confirmDuplicate）でなければ何も作らない
    if (!parsed.confirmDuplicate) {
      const { data: existing, error: existingError } = await supabase
        .from('store_profiles')
        .select('store_number')
        .eq('store_number', parsed.storeNumber)
        .limit(1);
      if (existingError) {
        log({ requestId, outcome: 'duplicate_lookup_error', code: existingError.code ?? null });
        return json({ error: 'Internal error' }, 500);
      }
      if (existing && existing.length > 0) {
        log({ requestId, outcome: 'store_already_has_account' });
        return json({ error: 'Store already has account' }, 409);
      }
    }

    // ⑦ ユーザー作成（app_metadata は付けない。メール確認済みとして作る）
    const { data: created, error: createError } = await supabase.auth.admin.createUser({
      email: parsed.email,
      password: parsed.password,
      email_confirm: true,
    });
    if (createError) {
      const res = classifyCreateUserError(createError.code);
      log({
        requestId,
        outcome: res.status === 409 ? 'email_exists' : 'create_user_error',
        code: createError.code ?? null,
      });
      return json({ error: res.error }, res.status);
    }
    const userId = created.user?.id;
    if (!userId) {
      log({ requestId, outcome: 'create_user_error', code: 'no_user_id' });
      return json({ error: 'Internal error' }, 500);
    }

    // ⑧ store_profiles に紐づける。失敗したら作ったユーザーを削除する
    const insertCode = await insertStoreProfile(supabase, parsed.storeNumber, userId);
    if (insertCode !== null) {
      const rollbackCode = await rollbackUser(supabase, userId);
      if (rollbackCode !== null) {
        // store_profiles の無いユーザーが残る。ログと作成日時から手で削除する
        log({ requestId, outcome: 'rollback_error', code: rollbackCode });
      }
      const res = classifyInsertError(insertCode === 'exception' ? null : insertCode);
      log({ requestId, outcome: 'insert_store_profile_error', code: insertCode });
      return json({ error: res.error }, res.status);
    }

    log({ requestId, outcome: 'created' });
    return json({ status: 'created' }, 201);
  } catch {
    log({ requestId, outcome: 'unexpected_error' });
    return json({ error: 'Internal error' }, 500);
  }
});

/** store_profiles を insert する。成功は null、失敗は Postgres のエラーコード（例外は 'exception'） */
async function insertStoreProfile(
  supabase: SupabaseClient,
  storeNumber: string,
  userId: string,
): Promise<string | null> {
  try {
    const { error } = await supabase
      .from('store_profiles')
      .insert({ store_number: storeNumber, user_id: userId });
    return error ? (error.code ?? 'unknown') : null;
  } catch {
    return 'exception';
  }
}

/** 作成したユーザーを削除する。成功は null、失敗はエラーコード。例外は投げない */
async function rollbackUser(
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
