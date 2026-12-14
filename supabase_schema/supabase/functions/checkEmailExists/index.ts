import { createClient } from 'npm:@supabase/supabase-js@2.118.0';

const RATE_LIMIT_MAX = 5;
const RATE_LIMIT_WINDOW_SECONDS = 5 * 60; // 5分

// メールアドレス・リクエスト本文はログに出さない（.claude/rules/supabase/edge-functions.md）
function log(event: Record<string, unknown>): void {
  console.log(JSON.stringify({ fn: 'checkEmailExists', ...event }));
}

Deno.serve(async (req) => {
  const requestId = crypto.randomUUID();
  if (req.method !== 'POST') {
    return new Response('Method not allowed', { status: 405 });
  }

  // ① Body を最初に読む（ReadableStream は先に消費しておく）
  const body = await req.json().catch(() => null);
  const email = body?.email;
  if (!email || typeof email !== 'string') {
    log({ requestId, outcome: 'invalid_request' });
    return new Response(
      JSON.stringify({ error: 'Invalid request' }),
      { status: 400, headers: { 'Content-Type': 'application/json' } },
    );
  }

  const supabase = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
  );

  // ② IPハッシュ生成
  // cf-connecting-ip を優先する（実際のクライアント IP が入るという報告に基づく。公式の保証は未確認。
  // 詳細は createPreSignupUser/contract.ts の clientIp）。無いときだけ x-forwarded-for の先頭
  // （クライアントが指定できる可能性がある）を使う。
  const rawIp = req.headers.get('cf-connecting-ip')?.trim() ||
    req.headers.get('x-forwarded-for')?.split(',')[0]?.trim() || 'unknown';
  const hashBuffer = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(rawIp));
  const ipHash = Array.from(new Uint8Array(hashBuffer))
    .map((b) => b.toString(16).padStart(2, '0')).join('');

  // ③ レート制限（集計と記録を RPC でアトミックに行う。失敗したら通さない: fail-closed）
  const { data: allowed, error: limitError } = await supabase.rpc('consume_rate_limit', {
    p_key: ipHash,
    p_max: RATE_LIMIT_MAX,
    p_window_seconds: RATE_LIMIT_WINDOW_SECONDS,
  });
  if (limitError || typeof allowed !== 'boolean') {
    log({ requestId, outcome: 'rate_limit_error', code: limitError?.code ?? null });
    return new Response(
      JSON.stringify({ error: 'Service unavailable' }),
      { status: 503, headers: { 'Content-Type': 'application/json' } },
    );
  }
  if (!allowed) {
    log({ requestId, outcome: 'rate_limited', ipHashPrefix: ipHash.slice(0, 8) });
    return new Response(
      JSON.stringify({ error: 'Too many requests' }),
      { status: 429, headers: { 'Content-Type': 'application/json' } },
    );
  }

  // ⑥ メールアドレスの重複チェック
  const { data: exists, error: rpcError } = await supabase
    .rpc('check_signup_email_exists', { input_email: email });

  if (rpcError) {
    log({ requestId, outcome: 'rpc_error', error: rpcError.message });
    return new Response(
      JSON.stringify({ error: 'Internal server error' }),
      { status: 500, headers: { 'Content-Type': 'application/json' } },
    );
  }

  log({ requestId, outcome: 'checked' });

  return new Response(
    JSON.stringify({ exists }),
    { status: 200, headers: { 'Content-Type': 'application/json' } },
  );
});
