// createPreSignupUser の純粋ロジック（Deno 固有 API に依存しない）。
// index.ts から使い、node:test でもそのまま実行できる（contract_test.ts）。

/** pre_signup_users.email の CHECK（char_length <= 128）と同じ */
export const EMAIL_MAX_LENGTH = 128;

/** pre_signup_users の valid_email CHECK と同じ正規表現（小文字化後の値に適用する） */
export const EMAIL_PATTERN = /^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/;

/** pre_signup_users.token の CHECK（char_length = 32）と同じ */
export const TOKEN_LENGTH = 32;
export const TOKEN_ALPHABET =
  'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
/** 256 を 62 で割った余りによる偏りを避けるため、248（= 62 * 4）以上のバイトは捨てる */
export const TOKEN_BYTE_LIMIT = 248;

/** トークン一意制約違反時の最大試行回数（初回を含む） */
export const INSERT_MAX_ATTEMPTS = 3;
/** PostgreSQL の unique_violation */
export const UNIQUE_VIOLATION_CODE = '23505';

export type ParseResult = { ok: true; email: string } | { ok: false };

export function normalizeEmail(raw: string): string {
  return raw.trim().toLowerCase();
}

export function isValidEmail(email: string): boolean {
  return email.length <= EMAIL_MAX_LENGTH && EMAIL_PATTERN.test(email);
}

/** req.json().catch(() => null) の結果を検証する */
export function parseRequest(body: unknown): ParseResult {
  if (typeof body !== 'object' || body === null || Array.isArray(body)) {
    return { ok: false };
  }
  const raw = (body as Record<string, unknown>).email;
  if (typeof raw !== 'string') return { ok: false };
  const email = normalizeEmail(raw);
  if (!isValidEmail(email)) return { ok: false };
  return { ok: true, email };
}

export type RandomBytes = (length: number) => Uint8Array;

export function defaultRandomBytes(length: number): Uint8Array {
  return crypto.getRandomValues(new Uint8Array(length));
}

/** 62 文字 [a-zA-Z0-9] から 32 桁。棄却法で剰余バイアスを避ける */
export function generateToken(
  randomBytes: RandomBytes = defaultRandomBytes,
): string {
  let token = '';
  while (token.length < TOKEN_LENGTH) {
    const bytes = randomBytes(TOKEN_LENGTH - token.length);
    for (const byte of bytes) {
      if (byte >= TOKEN_BYTE_LIMIT) continue;
      token += TOKEN_ALPHABET[byte % TOKEN_ALPHABET.length];
      if (token.length === TOKEN_LENGTH) break;
    }
  }
  return token;
}

/** IP 単位: 直近 5 分に 5 件まで */
export const IP_LIMIT_MAX = 5;
export const IP_LIMIT_WINDOW_SECONDS = 5 * 60;
/** メール単位: 直近 60 分に 3 件まで（メール爆撃対策。plus エイリアス・Gmail のドットは同一視する） */
export const EMAIL_LIMIT_MAX = 3;
export const EMAIL_LIMIT_WINDOW_SECONDS = 60 * 60;
/**
 * 全体: 直近 60 分に 100 件まで。IP ヘッダーを偽装されても、メール送信の総量に上限をかける
 * （偽装した IP ごとに別の枠を使われる経路を塞ぐ多層防御）。
 */
export const GLOBAL_LIMIT_MAX = 100;
export const GLOBAL_LIMIT_WINDOW_SECONDS = 60 * 60;

/** email_check_rate_limits を checkEmailExists と共有しないための名前空間 */
export const RATE_LIMIT_NAMESPACE = 'pre_signup:';

/**
 * クライアントの IP を取り出す。
 * cf-connecting-ip を優先する。Supabase の基盤が Cloudflare を経由し、このヘッダーに実際のクライアント IP が
 * 入るという報告に基づく（GitHub supabase/discussions #34647。公式ドキュメントでの保証は確認できていない。
 * 本番で付くか・クライアントの指定が上書きされるかは、ログの client_ip_source で確かめる）。
 * 無いときは x-forwarded-for の先頭にフォールバックする（クライアントが指定できる可能性がある。
 * GLOBAL_LIMIT が送信総量に上限をかける）。
 * 戻り値の source は、どのヘッダーを使ったかをログに残すため（値そのものは出さない）。
 */
export function clientIp(headers: {
  get(name: string): string | null;
}): { ip: string; source: 'cf-connecting-ip' | 'x-forwarded-for' | 'unknown' } {
  const cf = headers.get('cf-connecting-ip')?.trim();
  if (cf) return { ip: cf, source: 'cf-connecting-ip' };
  const xff = headers.get('x-forwarded-for')?.split(',')[0]?.trim();
  if (xff) return { ip: xff, source: 'x-forwarded-for' };
  return { ip: 'unknown', source: 'unknown' };
}

const GMAIL_DOMAINS = new Set(['gmail.com', 'googlemail.com']);

/**
 * メール単位のレート制限用に正規化する。`+` 以降を除き、Gmail はドットも除く。
 * 配送先は同じでも、別のメールアドレスとして数えられて制限を回避されるのを防ぐ。
 * 入力は normalizeEmail 済み（小文字）で、形式検証済みであること。
 */
export function emailRateLimitKey(email: string): string {
  const at = email.lastIndexOf('@');
  if (at < 0) return email;
  let local = email.slice(0, at);
  const domain = email.slice(at + 1);
  const plus = local.indexOf('+');
  if (plus >= 0) local = local.slice(0, plus);
  if (GMAIL_DOMAINS.has(domain)) local = local.replaceAll('.', '');
  return `${local}@${domain === 'googlemail.com' ? 'gmail.com' : domain}`;
}

/** ハッシュ前の入力文字列（種別ごとに名前空間を分け、checkEmailExists の生の IP のハッシュとも別にする） */
export function ipRateLimitKey(ip: string): string {
  return `${RATE_LIMIT_NAMESPACE}ip:${ip}`;
}
export function emailRateLimitInput(email: string): string {
  return `${RATE_LIMIT_NAMESPACE}email:${emailRateLimitKey(email)}`;
}
export const GLOBAL_RATE_LIMIT_INPUT = `${RATE_LIMIT_NAMESPACE}global`;

/** token の一意制約違反か（email には UNIQUE が無いので 23505 は token 起因） */
export function isTokenCollision(code: string | null | undefined): boolean {
  return code === UNIQUE_VIOLATION_CODE;
}
