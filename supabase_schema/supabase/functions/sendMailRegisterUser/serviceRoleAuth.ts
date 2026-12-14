// 呼び出し元が service_role かどうかの判定（Issue #1194）。外部に依存しない純粋なロジック
//
// この関数は Database Webhook 相当のトリガー（invoke_edge_function_webhook）からだけ呼ばれ、
// トリガーは Vault の service_role キーを `Authorization: Bearer` に付ける。
// `verify_jwt = true` は「このプロジェクトが署名した JWT か」しか見ないため、
// アプリに同梱された公開の anon キーの JWT でも通ってしまう。
//
// そこで、受け取った Bearer が、この関数の service_role キー（関数に自動で入る環境変数）と
// 完全一致するときだけ受け付ける。JWT の中身（role など）は読まない。
// - 署名の検証をゲートウェイ（verify_jwt）に任せない。偽造した JWT は一致しないので通らない
// - `verify_jwt` の設定や、`apikey` ヘッダーとの食い違いの挙動に依存しない
// - 新しい秘密情報は要らない
//
// 前提: Vault の service_role_key が、この関数が持つ service_role キーと同じ値であること。
// service_role キーを更新（ローテーション）したら、Vault も更新する（functions/README.md）。
//
// 同じ内容のファイルが、もう一方の関数（pushNotify / sendMailRegisterUser）のディレクトリにもある。デプロイ対象は
// functions/<名前>/ 単位で決まり、共通ディレクトリ（_shared）は関数として扱われてしまうため、関数ごとに置く。
// 変更するときは両方を揃える。

/** `Authorization: Bearer <token>` から token を取り出す。形式が違えば null */
export function extractBearerToken(authorization: string | null | undefined): string | null {
  if (typeof authorization !== 'string') return null
  const match = /^Bearer\s+(\S+)$/i.exec(authorization.trim())
  return match ? match[1] : null
}

async function digest(value: string): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value)))
}

/**
 * Bearer が service_role キーと一致するか。
 * 比較は SHA-256 に通してから行い、長さの違いや一致した長さが時間に表れないようにする
 * （exportArchiveToStorage/auth.ts の verifySecret と同じ方法）。
 * 期待するキーが未設定・空のときは、誰も通さない（拒否側に倒す）。
 */
export async function isServiceRoleRequest(
  authorization: string | null | undefined,
  expectedKey: string | undefined,
): Promise<boolean> {
  // 期待するキーが無いときに誰かを通さないための、明示的な防御。空のキーのダイジェストは、
  // 空でない Bearer のダイジェストと一致しないので、この行が無くても結果は同じになる（意図を残すために置く）
  if (expectedKey === undefined || expectedKey === '') return false
  const provided = extractBearerToken(authorization)
  if (provided === null) return false

  const [a, b] = await Promise.all([digest(provided), digest(expectedKey)])
  let diff = 0
  for (let i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i]
  }
  return diff === 0
}

/** 拒否時の応答。理由の詳細は本文に書かない */
export function unauthorizedResponse(): Response {
  return new Response(JSON.stringify({ error: 'Unauthorized' }), {
    status: 401,
    headers: { 'Content-Type': 'application/json' },
  })
}
