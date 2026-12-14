// FCM（Firebase Cloud Messaging）の送信結果の判定。外部に依存しない純粋なロジック
//
// 以前は FCM が 2xx 以外を返すと例外を投げていたため、無効になったトークン（アプリの
// 再インストールなどで残った古い端末の行）が 1 件でもあると、他の端末に送れていても
// 関数全体が 500 になり、同じ古い行で毎回失敗し続けていた。
// 端末ごとの結果を 3 種類に分け、無効なトークンは呼び出し側で空にして 200 で返す。
//
// FCM v1 のエラー: https://firebase.google.com/docs/reference/fcm/rest/v1/ErrorCode
//   UNREGISTERED (404): トークンが無効・期限切れ。以後も送れないので、トークンを消してよい
//   INVALID_ARGUMENT (400) などは、メッセージ側の誤りでもありうるため、トークンを消さず失敗として扱う

export type SendOutcome =
  | { kind: 'sent' }
  | { kind: 'unregistered' }
  | { kind: 'failed'; status: number; errorCode: string | null }

export interface OutcomeSummary {
  sent: number
  unregistered: number
  failed: number
  /** 失敗が 1 件でもあれば 500（Database Webhook の失敗として見えるようにする） */
  httpStatus: 200 | 500
}

/** FCM のエラー本文から、`details[].errorCode`（例: UNREGISTERED）を取り出す。無ければ null */
export function extractFcmErrorCode(body: unknown): string | null {
  if (typeof body !== 'object' || body === null) return null
  const error = (body as { error?: unknown }).error
  if (typeof error !== 'object' || error === null) return null
  const details = (error as { details?: unknown }).details
  if (!Array.isArray(details)) return null
  for (const detail of details) {
    if (typeof detail !== 'object' || detail === null) continue
    const code = (detail as { errorCode?: unknown }).errorCode
    if (typeof code === 'string' && code.length > 0) return code
  }
  return null
}

/**
 * HTTP ステータスとエラー本文から、端末 1 台分の結果を決める。
 * UNREGISTERED は、`errorCode` が UNREGISTERED のときだけ。404 だけでは決めない
 * （プロジェクトの設定誤りでも 404 NOT_FOUND になり、その場合に全員のトークンを消してしまうため）
 */
export function classifyFcmResponse(status: number, body: unknown): SendOutcome {
  if (status >= 200 && status <= 299) return { kind: 'sent' }
  const errorCode = extractFcmErrorCode(body)
  if (status === 404 && errorCode === 'UNREGISTERED') return { kind: 'unregistered' }
  return { kind: 'failed', status, errorCode }
}

export function summarizeOutcomes(outcomes: readonly SendOutcome[]): OutcomeSummary {
  let sent = 0
  let unregistered = 0
  let failed = 0
  for (const outcome of outcomes) {
    if (outcome.kind === 'sent') sent += 1
    else if (outcome.kind === 'unregistered') unregistered += 1
    else failed += 1
  }
  return { sent, unregistered, failed, httpStatus: failed > 0 ? 500 : 200 }
}
