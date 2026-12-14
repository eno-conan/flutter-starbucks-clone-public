// 会話注文の発話解釈 API（Claude）
//
// Flutter アプリの RemoteOrderAssistantGateway と同じ契約で動く。
//   POST /functions/v1/orderAssistant
//     body: {"data": {text, draft, productNames, storeNames, history, categoryNames}}
//           （history・categoryNames は省略可。旧アプリのリクエストも受理する）
//   200 → {"result": {intent, 注文変更案, targetField?, questionTopic?, categoryQuery?, reply?}}
// モデルが返すのは発話の意図と「注文変更案」だけで、カート更新や注文確定は行わない。
// 返した変更案は、アプリ側の OrderDraftResolver がカタログと再照合する。
// 画面に出してよいモデルの文章は、intent=other で返信規則（checkReply）を通った reply だけ。
// 事実に関わる文面（照合結果・変更内容・価格への返答など）はアプリが決定的に作る。
//
// 必要な環境変数（supabase secrets set）:
//   ANTHROPIC_API_KEY        Anthropic の API キー（コミットしない）
//   ORDER_ASSISTANT_MODEL    任意。使うモデル ID（既定: claude-haiku-5-5）。評価の結果で固定した
// SUPABASE_URL / SUPABASE_ANON_KEY は Supabase が自動で渡す。

import Anthropic from 'npm:@anthropic-ai/sdk@0.133.0';
import { createClient } from 'npm:@supabase/supabase-js@2.118.0';

import {
  buildMessageParams,
  parseRequest,
  promptVersion,
  replyDropReasons,
  sanitizeInterpretation,
  toResponseBody,
} from './contract.ts';
import { RateLimiter } from './rate_limiter.ts';

const DEFAULT_MODEL = 'claude-haiku-5-5';

// アプリ側のタイムアウト（15秒）より短くして、遅い場合は代替系（スタブ）に切り替えさせる
const MODEL_TIMEOUT_MS = 12_000;

// 利用者ごとの上限（Dart サーバーと同じ。インスタンス内メモリのため乱用の抑止にとどまる）
const RATE_LIMIT_MAX = 20;
const RATE_LIMIT_WINDOW_MS = 60_000;

// 安全分類器による拒否時に、サーバー側で別モデルへ切り替える設定に対応するモデル
const SERVER_FALLBACK_MODELS = /^claude-(opus-5|sonnet-5-5|fable-5)/;
const SERVER_FALLBACK_BETA = 'server-side-fallback-2026-07-01';

const rateLimiter = new RateLimiter(RATE_LIMIT_MAX, RATE_LIMIT_WINDOW_MS);

let anthropicClient: Anthropic | null = null;

function getAnthropic(): Anthropic | null {
  if (anthropicClient) return anthropicClient;
  const apiKey = Deno.env.get('ANTHROPIC_API_KEY');
  if (!apiKey) return null;
  // 再試行はしない（遅延が積み上がるより、早く代替系へ切り替えるほうがよい）
  anthropicClient = new Anthropic({ apiKey, timeout: MODEL_TIMEOUT_MS, maxRetries: 0 });
  return anthropicClient;
}

type AuthResult =
  | { status: 'ok'; userId: string }
  | { status: 'unauthorized' }
  | { status: 'unavailable' };

// Authorization ヘッダーのトークンを Supabase Auth で検証し、利用者IDを返す。
// verify_jwt は匿名キーのトークンも通すため、ログイン済みの利用者であることをここで確かめる。
// リクエスト本文の userId は信用しない。
async function authenticate(req: Request): Promise<AuthResult> {
  const header = req.headers.get('Authorization') ?? '';
  const match = /^bearer\s+(.+)$/i.exec(header);
  if (!match) return { status: 'unauthorized' };

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  if (!supabaseUrl || !anonKey) return { status: 'unavailable' };

  try {
    const supabase = createClient(supabaseUrl, anonKey);
    const { data, error } = await supabase.auth.getUser(match[1].trim());
    if (error || !data.user) return { status: 'unauthorized' };
    return { status: 'ok', userId: data.user.id };
  } catch {
    return { status: 'unavailable' };
  }
}

function jsonResponse(status: number, body: unknown, requestId: string, extra?: HeadersInit) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', 'X-Request-Id': requestId, ...extra },
  });
}

// ログに残すのは、リクエストID・処理時間・トークン量・結果だけ。
// 発話本文・利用者IDは残さない（Dart サーバーと同じ方針）。
function log(event: Record<string, unknown>): void {
  console.log(JSON.stringify({ fn: 'orderAssistant', ...event }));
}

Deno.serve(async (req) => {
  const requestId = crypto.randomUUID();

  if (req.method !== 'POST') {
    return jsonResponse(405, { error: 'Method not allowed' }, requestId);
  }

  const auth = await authenticate(req);
  if (auth.status === 'unauthorized') {
    return jsonResponse(401, { error: 'Unauthorized' }, requestId);
  }
  if (auth.status === 'unavailable') {
    log({ requestId, outcome: 'auth_unavailable' });
    return jsonResponse(503, { error: 'Auth unavailable' }, requestId);
  }

  if (!rateLimiter.tryAcquire(auth.userId)) {
    log({ requestId, outcome: 'rate_limited' });
    return jsonResponse(429, { error: 'Too many requests' }, requestId, { 'Retry-After': '60' });
  }

  const body = await req.json().catch(() => null);
  const parsed = parseRequest(body);
  if (!parsed.ok) {
    return jsonResponse(400, { error: parsed.message }, requestId);
  }

  const anthropic = getAnthropic();
  if (!anthropic) {
    log({ requestId, outcome: 'missing_api_key' });
    return jsonResponse(500, { error: 'Server misconfigured' }, requestId);
  }

  const model = Deno.env.get('ORDER_ASSISTANT_MODEL') ?? DEFAULT_MODEL;
  const useServerFallback = SERVER_FALLBACK_MODELS.test(model);
  const startedAt = performance.now();

  try {
    const response = await anthropic.beta.messages.create({
      // 評価（eval.ts）と同じリクエスト。思考は浅くしてよい（抽出だけの短い処理）
      ...buildMessageParams(parsed.value, model),
      ...(useServerFallback ? { betas: [SERVER_FALLBACK_BETA], fallbacks: 'default' as const } : {}),
    });

    const latencyMs = Math.round(performance.now() - startedAt);
    const meta = {
      requestId,
      model,
      promptVersion: await promptVersion(),
      historyCount: parsed.value.history.length,
      latencyMs,
      stopReason: response.stop_reason,
      inputTokens: response.usage.input_tokens,
      outputTokens: response.usage.output_tokens,
    };

    // 拒否・途中切れは変更案として使えない。アプリは代替系（スタブ）で解釈を続ける
    if (response.stop_reason === 'refusal' || response.stop_reason === 'max_tokens') {
      log({ ...meta, outcome: 'unusable_stop_reason' });
      return jsonResponse(502, { error: 'Model could not produce a result' }, requestId);
    }

    const textBlock = response.content.find((block) => block.type === 'text');
    let output: unknown;
    try {
      output = textBlock && textBlock.type === 'text' ? JSON.parse(textBlock.text) : undefined;
    } catch {
      output = undefined;
    }
    if (output === undefined) {
      log({ ...meta, outcome: 'invalid_output' });
      return jsonResponse(502, { error: 'Invalid model output' }, requestId);
    }

    const interpretation = sanitizeInterpretation(output, parsed.value);
    // 捨てた reply は規則名だけを残す（本文は残さない）
    const replyDropped = replyDropReasons(output, interpretation, parsed.value);
    log({
      ...meta,
      outcome: 'ok',
      intent: interpretation.intent,
      ...(replyDropped.length > 0 ? { replyDropped } : {}),
    });
    return jsonResponse(200, toResponseBody(interpretation), requestId);
  } catch (error) {
    const status = error instanceof Anthropic.APIError ? error.status : undefined;
    log({
      requestId,
      model,
      latencyMs: Math.round(performance.now() - startedAt),
      outcome: 'model_error',
      upstreamStatus: status,
      errorName: error instanceof Error ? error.name : 'unknown',
    });
    return jsonResponse(502, { error: 'Model request failed' }, requestId);
  }
});
