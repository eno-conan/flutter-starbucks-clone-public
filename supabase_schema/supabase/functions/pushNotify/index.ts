import { createClient } from 'npm:@supabase/supabase-js@2.118.0'
import { JWT } from 'npm:google-auth-library@9.15.1'
import { classifyFcmResponse, summarizeOutcomes, type SendOutcome } from './fcmResult.ts'
import { isServiceRoleRequest, unauthorizedResponse } from './serviceRoleAuth.ts'
// https://supabase.com/docs/guides/functions/examples/push-notifications?queryGroups=platform&platform=fcm

// Firebase の認証情報は Supabase Secrets（FIREBASE_SERVICE_ACCOUNT）から読む。
//
// 以前は service-account.json を静的 import していた（公式サンプルの実装）。
// しかしこのファイルは認証情報のため Git 管理外で、CI からは参照できない。
// その結果 Edge Function だけが CI の検証・デプロイ対象から外れ、
// Step 2 の型変更に追従できないまま本番に残る事故につながった（Issue #943）。
//
// 未設定の場合はモジュール初期化時に落とす。
// 「通知していないのに 200 を返す」状態を増やさないため、黙って握りつぶさない。
interface ServiceAccount {
  client_email: string;
  private_key: string;
  project_id: string;
}

const isServiceAccount = (value: unknown): value is ServiceAccount => {
  if (typeof value !== 'object' || value === null) return false
  const record = value as Record<string, unknown>
  return (['client_email', 'private_key', 'project_id'] as const).every(
    (key) => typeof record[key] === 'string' && (record[key] as string).length > 0,
  )
}

const rawServiceAccount = Deno.env.get('FIREBASE_SERVICE_ACCOUNT')
if (!rawServiceAccount) {
  throw new Error('FIREBASE_SERVICE_ACCOUNT is not set')
}

// 素の JSON.parse だと "position 1" としか出ず、原因が secret 側にあると分からない。
// 実際、シェルのクォート処理で二重引用符が剥がれた値が登録され、ここで停止した。
// 認証情報なので値は絶対に出さず、長さと先頭2文字だけで壊れ方を示す。
let parsed: unknown
try {
  parsed = JSON.parse(rawServiceAccount)
} catch (error) {
  throw new Error(
    'FIREBASE_SERVICE_ACCOUNT is not valid JSON ' +
      `(length=${rawServiceAccount.length}, ` +
      `starts with ${JSON.stringify(rawServiceAccount.slice(0, 2))}): ${String(error)}`,
  )
}

// JSON.parse は文字列や配列も通す（値全体がさらに引用符で囲まれた場合など）。
// ここで落とさないと、client_email が undefined のまま FCM が 401 を返す形でしか
// 表面化せず、原因の特定に時間がかかる。
if (!isServiceAccount(parsed)) {
  throw new Error(
    'FIREBASE_SERVICE_ACCOUNT: client_email / private_key / project_id が揃っていない',
  )
}
const serviceAccount: ServiceAccount = parsed

interface Order {
  id: string;
  user_id: string;
  order_id: string;
  created_at: string; // ISO形式の日時文字列
  order_type: number;
  updated_at: string; // ISO形式の日時文字列
  store_number: string;
  pickup_number: string;
  usage: number;
  payment_method: string;
  price_with_tax: number;
  // provided_status_enum: 'pending' | 'preparing' | 'provided' | 'cancelled'
  // （Issue #938 Step 2 で text の '0'/'1'/'2'/'99' から移行）
  provided_status: 'pending' | 'preparing' | 'provided' | 'cancelled';
  price_without_tax: number;
  tax_rate: number;
}

interface WebhookPayload {
  type: 'UPDATE'
  table: string
  record: Order
  schema: 'public'
  old_record: Order
}

const supabase = createClient(
  Deno.env.get('SUPABASE_URL')!,
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
)

// 利用者 ID・FCM トークン・payload 全体はログに出さない（.claude/rules/supabase/edge-functions.md）
function log(event: Record<string, unknown>): void {
  console.log(JSON.stringify({ fn: 'pushNotify', ...event }))
}

Deno.serve(async (req) => {
  const requestId = crypto.randomUUID()

  // 呼び出し元はトリガー（service_role）だけ。受け取った Bearer がこの関数の service_role キーと
  // 一致しなければ拒否する。verify_jwt = true は公開の anon キーも通すため（Issue #1194）
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (!(await isServiceRoleRequest(req.headers.get('Authorization'), serviceKey))) {
    log({ requestId, outcome: 'unauthorized' })
    return unauthorizedResponse()
  }

  const payload: WebhookPayload = await req.json()

  // 未受付 → 準備完了 に変わったレコードだけが通知対象
  if (payload.old_record.provided_status === 'pending' && payload.record.provided_status === 'preparing') {
    const { data } = await supabase
      .from('user_fcm_tokens')
      .select('device_id, fcm_token, is_notify')
      .eq('user_id', payload.record.user_id)

    // デバイス未登録の場合
    if (!data || data.length === 0) {
      log({ requestId, outcome: 'no_fcm_tokens' })
      return new Response('No data found', { status: 404 })
    }

    // is_notify が true かつ fcm_token が存在するデバイスのみ通知対象
    // （Issue #938 Step 2 で is_notify は integer から boolean になった）
    const notifyTargets = data.filter(d => d.is_notify === true && d.fcm_token)
    if (notifyTargets.length === 0) {
      return new Response('Notify flag is off', { status: 200 })
    }

    const accessToken = await getAccessToken({
      clientEmail: serviceAccount.client_email,
      privateKey: serviceAccount.private_key,
    })

    // 全デバイスに並列送信。端末ごとの結果を分けて扱い、1 台の失敗で他の端末の結果を巻き込まない
    const outcomes = await Promise.all(
      notifyTargets.map(async (device): Promise<SendOutcome> => {
        const outcome = await sendFcmNotification(accessToken, device.fcm_token, payload.record)
        if (outcome.kind === 'unregistered') {
          await clearUnregisteredToken(requestId, payload.record.user_id, device.device_id, device.fcm_token)
        }
        return outcome
      })
    )

    const summary = summarizeOutcomes(outcomes)
    const failure = outcomes.find((o) => o.kind === 'failed')
    log({
      requestId,
      outcome: summary.failed > 0 ? 'fcm_failed' : 'done',
      sent: summary.sent,
      unregistered: summary.unregistered,
      failed: summary.failed,
      ...(failure?.kind === 'failed' ? { fcmStatus: failure.status, fcmErrorCode: failure.errorCode } : {}),
    })

    // 送信先の内訳だけを返す（トークン・利用者 ID は含めない）
    const { httpStatus, ...counts } = summary
    return new Response(JSON.stringify(counts), {
      status: httpStatus,
      headers: { 'Content-Type': 'application/json' },
    })
  } else {
    return new Response(JSON.stringify({}), {
      headers: { 'Content-Type': 'application/json' },
    })
  }
})

const sendFcmNotification = async (
  accessToken: string,
  fcmToken: string,
  order: Order,
): Promise<SendOutcome> => {
  try {
    const res = await fetch(
      `https://fcm.googleapis.com/v1/projects/${serviceAccount.project_id}/messages:send`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${accessToken}`,
        },
        body: JSON.stringify({
          message: {
            token: fcmToken,
            notification: {
              title: `【受取番号:${order.pickup_number}】`,
              body: '商品のご用意ができました！お待ちしております',
            },
            data: {
              order_id: order.order_id,
            },
          },
        }),
      }
    )

    const resData: unknown = await res.json().catch(() => null)
    return classifyFcmResponse(res.status, resData)
  } catch {
    // ネットワークエラーなど。本文・トークンは出さない
    return { kind: 'failed', status: 0, errorCode: null }
  }
}

// FCM が UNREGISTERED と返したトークンを空にする（行は残す）
//
// 行を消すと、その端末の通知設定（is_notify）も消えてしまう。アプリの clearFcmToken と同じく、
// トークンだけを空にする。pushNotify は fcm_token が空の行へは送らない。
// 端末がその後に新しいトークンを登録していた場合に消してしまわないよう、
// 「送信に使ったトークンと同じ値のとき」だけ更新する。
// 空にできなくても通知自体は処理済みなので、失敗は WARN にとどめ、リクエストは失敗にしない。
const clearUnregisteredToken = async (
  requestId: string,
  userId: string,
  deviceId: string,
  fcmToken: string,
): Promise<void> => {
  try {
    const { error } = await supabase
      .from('user_fcm_tokens')
      .update({ fcm_token: null })
      .eq('user_id', userId)
      .eq('device_id', deviceId)
      .eq('fcm_token', fcmToken)
    if (error) {
      log({ requestId, outcome: 'token_clear_failed', code: error.code })
    }
  } catch {
    // 通信エラーなどで投げられても、他の端末の結果まで失わせない（Promise.all 全体が reject するため）
    log({ requestId, outcome: 'token_clear_failed' })
  }
}

const getAccessToken = ({
  clientEmail,
  privateKey,
}: {
  clientEmail: string
  privateKey: string
}): Promise<string> => {
  return new Promise((resolve, reject) => {
    const jwtClient = new JWT({
      email: clientEmail,
      key: privateKey,
      scopes: ['https://www.googleapis.com/auth/firebase.messaging'],
    })
    jwtClient.authorize((err, tokens) => {
      if (err) {
        reject(err)
        return
      }
      resolve(tokens!.access_token!)
    })
  })
}