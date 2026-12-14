// exportArchiveToStorage の呼び出し元の検証（Issue #979）
//
// 正規の呼び出し元は pg_cron → trigger_export_archive_to_storage() → net.http_post() だけ。
// この関数は Authorization ヘッダーを付けられない（verify_jwt = false が必須）ため、
// Vault に登録した共有シークレットを `x-export-secret` ヘッダーで送り、ここで照合する。
//
// 段階的に導入する（月次のジョブを黙って止めないため）:
//   monitor（既定）: 検証の結果をログに残すだけで、リクエストは通す
//   enforce       : 検証に通らないリクエストを拒否する
//
// このファイルは外部依存を持たない。Deno / Node のどちらでもテストできる。

/** シークレットを受け取るヘッダー名 */
export const SECRET_HEADER = 'x-export-secret';

export type AuthMode = 'monitor' | 'enforce';

/**
 * シークレットの検証結果。
 *   valid          : 一致した
 *   invalid        : 送られてきたが、一致しない
 *   missing        : ヘッダーが無い・空
 *   not_configured : この関数側にシークレットが設定されていない
 */
export type SecretVerdict = 'valid' | 'invalid' | 'missing' | 'not_configured';

export interface AuthDecision {
  allow: boolean;
  status: number;
  /** 拒否時のレスポンス本文（理由は詳しく返さない） */
  error?: string;
  /** monitor で通したが、enforce なら拒否していた理由（ログ用） */
  wouldReject?: string;
}

/** モード。'enforce' と明示されたときだけ強制し、それ以外（未設定を含む）は monitor にする */
export function parseAuthMode(value: string | undefined): AuthMode {
  return value?.trim().toLowerCase() === 'enforce' ? 'enforce' : 'monitor';
}

/**
 * 送られてきたシークレットを検証する。
 *
 * 比較は SHA-256 に通してから行い、長さの違いや一致した長さが時間に表れないようにする。
 */
export async function verifySecret(
  provided: string | null,
  expected: string | undefined,
): Promise<SecretVerdict> {
  if (expected === undefined || expected === '') return 'not_configured';
  if (provided === null || provided === '') return 'missing';

  const [a, b] = await Promise.all([digest(provided), digest(expected)]);
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0 ? 'valid' : 'invalid';
}

/** モード・メソッド・検証結果から、通すか拒否するかを決める */
export function decide(input: {
  mode: AuthMode;
  method: string;
  verdict: SecretVerdict;
}): AuthDecision {
  const { mode, method, verdict } = input;

  if (mode === 'monitor') {
    // 通す。ただし enforce なら拒否していた理由を残して、切り替え前に確認できるようにする
    const wouldReject =
      verdict !== 'valid' ? `secret_${verdict}` : method !== 'POST' ? 'method_not_allowed' : undefined;
    return { allow: true, status: 200, ...(wouldReject ? { wouldReject } : {}) };
  }

  // enforce: シークレット側を先に判定する（未認証の相手にメソッドの可否を教えない）
  if (verdict === 'not_configured') {
    // 検証できない状態で通さない（シークレットの設定漏れは拒否側に倒す）
    return { allow: false, status: 500, error: 'Server misconfigured' };
  }
  if (verdict !== 'valid') {
    return { allow: false, status: 401, error: 'Unauthorized' };
  }
  if (method !== 'POST') {
    return { allow: false, status: 405, error: 'Method not allowed' };
  }
  return { allow: true, status: 200 };
}

async function digest(value: string): Promise<Uint8Array> {
  const bytes = new TextEncoder().encode(value);
  return new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
}
