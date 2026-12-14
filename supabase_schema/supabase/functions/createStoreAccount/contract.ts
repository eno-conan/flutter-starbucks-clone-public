// createStoreAccount の純粋ロジック（Deno 固有 API に依存しない）。
// index.ts から使い、node:test でもそのまま実行できる（contract_test.ts）。

/** 店舗番号: 半角数字 4 桁の文字列（数値・全角数字・桁違いは不可） */
export const STORE_NUMBER_PATTERN = /^\d{4}$/;

export const EMAIL_MAX_LENGTH = 254;

/** パスワードの長さ（completeSignup/contract.ts と同じ要件。関数をまたぐ import を避けるため複製） */
export const PASSWORD_MIN_LENGTH = 6;
export const PASSWORD_MAX_LENGTH = 20;

export type ParseResult =
  | {
    ok: true;
    email: string;
    storeNumber: string;
    password: string;
    confirmDuplicate: boolean;
  }
  | { ok: false };

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

/**
 * パスワードの要件: 6〜20 文字で、小文字・大文字・（数字または記号）をそれぞれ 1 文字以上含む。
 * 出典: supabase/functions/completeSignup/contract.ts の isValidPassword（同じ要件を複製）。
 */
export function isValidPassword(password: string): boolean {
  if (
    password.length < PASSWORD_MIN_LENGTH ||
    password.length > PASSWORD_MAX_LENGTH
  ) {
    return false;
  }
  return /[a-z]/.test(password) && /[A-Z]/.test(password) &&
    /[^A-Za-z]/.test(password);
}

/** trim して小文字化したメール。空・長すぎ・形式不正は null */
export function normalizeEmail(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const email = value.trim().toLowerCase();
  if (email.length === 0 || email.length > EMAIL_MAX_LENGTH) return null;
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return null;
  return email;
}

/** req.json().catch(() => null) の結果を検証する */
export function parseRequest(body: unknown): ParseResult {
  if (!isRecord(body)) return { ok: false };
  const { storeNumber, password, confirmDuplicate } = body;
  const email = normalizeEmail(body.email);
  if (email === null) return { ok: false };
  if (typeof storeNumber !== 'string' || !STORE_NUMBER_PATTERN.test(storeNumber)) {
    return { ok: false };
  }
  if (typeof password !== 'string' || !isValidPassword(password)) {
    return { ok: false };
  }
  if (confirmDuplicate !== undefined && typeof confirmDuplicate !== 'boolean') {
    return { ok: false };
  }
  return {
    ok: true,
    email,
    storeNumber,
    password,
    confirmDuplicate: confirmDuplicate === true,
  };
}

/**
 * 管理者かどうか。app_metadata.role が 'store_admin' のときだけ true。
 * app_metadata はクライアントから書き換えられない（user_metadata は書き換えられるので見ない）。
 */
export function isStoreAdmin(
  user: { app_metadata?: Record<string, unknown> | null } | null | undefined,
): boolean {
  return user?.app_metadata?.role === 'store_admin';
}

/**
 * MFA を済ませたセッション（aal2）かどうか。claims.aal が 'aal2' のときだけ true。
 * claims は auth.getClaims（署名検証済み）の結果を渡す。自分で JWT を解読した値は渡さない。
 * パスワードだけのセッションは 'aal1'。aal が無い・想定外の値は false（fail-closed）。
 */
export function isAal2(
  claims: { aal?: unknown } | null | undefined,
): boolean {
  return claims?.aal === 'aal2';
}

export type ErrorResponse = { status: number; error: string };

/** GoTrue admin API が、登録済みメールに返すエラーコード */
export function isEmailExists(code: string | null | undefined): boolean {
  return code === 'email_exists' || code === 'user_already_exists';
}

/** auth.admin.createUser のエラー → 応答 */
export function classifyCreateUserError(
  code: string | null | undefined,
): ErrorResponse {
  if (isEmailExists(code)) {
    return { status: 409, error: 'Email already exists' };
  }
  return { status: 500, error: 'Internal error' };
}

/** store_profiles insert のエラー（Postgres のコード）→ 応答 */
export function classifyInsertError(
  code: string | null | undefined,
): ErrorResponse {
  if (code === '23503') return { status: 400, error: 'Unknown store' };
  // 23505 は user_id の重複で、新規ユーザーでは起きない（store_number に一意制約は無い）。500 にする
  return { status: 500, error: 'Internal error' };
}
