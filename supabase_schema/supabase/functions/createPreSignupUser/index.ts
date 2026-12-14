// ユーザー仮登録（Issue #1094）
//
// エンドポイント: POST /functions/v1/createPreSignupUser（verify_jwt = false。未ログインの利用者が呼ぶ）
// リクエスト:    { "email": string }   ※ trim + 小文字化したうえで検証する
// レスポンス:
//   201 { "status": "created" }
//   400 { "error": "Invalid request" }
//   405 Method not allowed
//   409 { "error": "Email already registered" }
//   429 { "error": "Too many requests" } + Retry-After
//   500 { "error": "Server misconfigured" | "Internal server error" }
//   503 { "error": "Service unavailable" }（レート制限の集計・記録の失敗。fail-closed）
//
// トークンはサーバー側で生成し、pre_signup_users へ INSERT する。INSERT を契機に
// Database Webhook（sendMailRegisterUser）が登録メール（トークン入り URL）を送る。
// そのため、レスポンスにトークンやメールアドレスを含めてはならない
// （含めると他人のメールアドレスで仮登録し、そのトークンで本登録できてしまう）。
//
// 処理順: 入力検証 → IP 単位 → 全体 → 登録済み確認 → メール単位 → INSERT
//   レート制限は RPC consume_rate_limit（アトミック。失敗したら 503 で通さない）
//
// 必要な環境変数（Edge Function に自動提供される）:
//   SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY
//
// ログはメール・トークン・リクエスト本文・IP の生の値を出さない。DB エラーは code だけ出す。

import { createClient } from 'npm:@supabase/supabase-js@2.118.0';

import {
  clientIp,
  EMAIL_LIMIT_MAX,
  EMAIL_LIMIT_WINDOW_SECONDS,
  emailRateLimitInput,
  generateToken,
  GLOBAL_LIMIT_MAX,
  GLOBAL_LIMIT_WINDOW_SECONDS,
  GLOBAL_RATE_LIMIT_INPUT,
  INSERT_MAX_ATTEMPTS,
  IP_LIMIT_MAX,
  IP_LIMIT_WINDOW_SECONDS,
  ipRateLimitKey,
  isTokenCollision,
  parseRequest,
} from './contract.ts';

function log(event: Record<string, unknown>): void {
  console.log(JSON.stringify({ fn: 'createPreSignupUser', ...event }));
}

function json(
  body: unknown,
  status: number,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', ...extraHeaders },
  });
}

async function sha256Hex(input: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    'SHA-256',
    new TextEncoder().encode(input),
  );
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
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

  // ① 入力検証
  const body = await req.json().catch(() => null);
  const parsed = parseRequest(body);
  if (!parsed.ok) {
    log({ requestId, outcome: 'invalid_request' });
    return json({ error: 'Invalid request' }, 400);
  }
  const email = parsed.email;

  const supabase = createClient(supabaseUrl, serviceRoleKey);

  // レート制限は RPC consume_rate_limit で、集計と記録をアトミックに行う
  // （SELECT してから INSERT する方式は、並行リクエストが上限を超えて通り抜けた）。
  // 失敗したら通さない（fail-closed）。拒否したリクエストは記録しない。
  async function consume(
    input: string,
    max: number,
    windowSeconds: number,
  ): Promise<'allowed' | 'limited' | 'error'> {
    const { data, error } = await supabase.rpc('consume_rate_limit', {
      p_key: await sha256Hex(input),
      p_max: max,
      p_window_seconds: windowSeconds,
    });
    if (error || typeof data !== 'boolean') {
      log({ requestId, outcome: 'rate_limit_error', code: error?.code ?? null });
      return 'error';
    }
    return data ? 'allowed' : 'limited';
  }

  function rejected(result: 'limited' | 'error', outcome: string, retryAfter: number): Response {
    if (result === 'error') return json({ error: 'Service unavailable' }, 503);
    log({ requestId, outcome });
    return json({ error: 'Too many requests' }, 429, { 'Retry-After': String(retryAfter) });
  }

  // ② IP 単位（checkEmailExists と枠を共有しない名前空間）
  const { ip, source } = clientIp(req.headers);
  log({ requestId, outcome: 'client_ip_source', source });
  const ipResult = await consume(ipRateLimitKey(ip), IP_LIMIT_MAX, IP_LIMIT_WINDOW_SECONDS);
  if (ipResult !== 'allowed') {
    return rejected(ipResult, 'rate_limited_ip', IP_LIMIT_WINDOW_SECONDS);
  }

  // ③ 全体（IP ヘッダーを偽装されても、送信メールの総量に上限をかける）
  const globalResult = await consume(
    GLOBAL_RATE_LIMIT_INPUT,
    GLOBAL_LIMIT_MAX,
    GLOBAL_LIMIT_WINDOW_SECONDS,
  );
  if (globalResult !== 'allowed') {
    return rejected(globalResult, 'rate_limited_global', GLOBAL_LIMIT_WINDOW_SECONDS);
  }

  // ④ 登録済み確認
  const { data: exists, error: rpcError } = await supabase.rpc(
    'check_signup_email_exists',
    { input_email: email },
  );
  if (rpcError) {
    log({ requestId, outcome: 'rpc_error', code: rpcError.code ?? null });
    return json({ error: 'Internal server error' }, 500);
  }
  if (exists === true) {
    log({ requestId, outcome: 'already_registered' });
    return json({ error: 'Email already registered' }, 409);
  }

  // ④' メール単位（メール爆撃対策。+エイリアス・Gmail のドットは同一視する）
  const emailResult = await consume(
    emailRateLimitInput(email),
    EMAIL_LIMIT_MAX,
    EMAIL_LIMIT_WINDOW_SECONDS,
  );
  if (emailResult !== 'allowed') {
    return rejected(emailResult, 'rate_limited_email', EMAIL_LIMIT_WINDOW_SECONDS);
  }

  // ⑤ INSERT（トークンはサーバー側で生成。一意制約違反のときだけ作り直す）
  for (let attempt = 1; attempt <= INSERT_MAX_ATTEMPTS; attempt++) {
    const { error: insertError } = await supabase
      .from('pre_signup_users')
      .insert({ token: generateToken(), email });
    if (!insertError) {
      log({ requestId, outcome: 'created', attempt });
      return json({ status: 'created' }, 201);
    }
    if (isTokenCollision(insertError.code) && attempt < INSERT_MAX_ATTEMPTS) {
      log({ requestId, outcome: 'token_collision_retry', attempt });
      continue;
    }
    log({ requestId, outcome: 'insert_error', code: insertError.code ?? null });
    return json({ error: 'Internal server error' }, 500);
  }

  // ループは必ず上で return する。型の網羅のために置く
  return json({ error: 'Internal server error' }, 500);
});
