// fcmResult.ts のテスト
//
// 実行（supabase_schema/ で）: node --experimental-strip-types --test "supabase/functions/pushNotify/*_test.ts"
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';

import { classifyFcmResponse, extractFcmErrorCode, summarizeOutcomes } from './fcmResult.ts';

// 本番ログに出た UNREGISTERED のレスポンス本文と同じ形
const unregisteredBody = {
  error: {
    code: 404,
    message: 'NotRegistered',
    status: 'NOT_FOUND',
    details: [
      { '@type': 'type.googleapis.com/google.firebase.fcm.v1.FcmError', errorCode: 'UNREGISTERED' },
    ],
  },
};

describe('extractFcmErrorCode', () => {
  it('details の errorCode を取り出すこと', () => {
    assert.equal(extractFcmErrorCode(unregisteredBody), 'UNREGISTERED');
  });

  it('形が違う本文では null を返し、例外を投げないこと', () => {
    for (const body of [null, undefined, 'x', 42, {}, { error: null }, { error: {} }, { error: { details: 'x' } }, { error: { details: [null, 1, {}] } }]) {
      assert.equal(extractFcmErrorCode(body), null);
    }
  });
});

describe('classifyFcmResponse', () => {
  it('2xx は送信成功にすること', () => {
    assert.deepEqual(classifyFcmResponse(200, { name: 'projects/p/messages/1' }), { kind: 'sent' });
  });

  it('404 かつ errorCode が UNREGISTERED のときだけ、無効なトークンにすること', () => {
    assert.deepEqual(classifyFcmResponse(404, unregisteredBody), { kind: 'unregistered' });
  });

  it('404 でも UNREGISTERED でなければ失敗にすること（設定誤りで全員のトークンを消さない）', () => {
    const body = { error: { code: 404, status: 'NOT_FOUND', message: 'Requested entity was not found.' } };
    assert.deepEqual(classifyFcmResponse(404, body), { kind: 'failed', status: 404, errorCode: null });
  });

  it('UNREGISTERED でも 404 以外のステータスなら失敗にすること', () => {
    assert.deepEqual(classifyFcmResponse(500, unregisteredBody), { kind: 'failed', status: 500, errorCode: 'UNREGISTERED' });
  });

  it('INVALID_ARGUMENT・認証エラー・サーバーエラーは失敗にすること', () => {
    const invalid = { error: { code: 400, details: [{ errorCode: 'INVALID_ARGUMENT' }] } };
    assert.deepEqual(classifyFcmResponse(400, invalid), { kind: 'failed', status: 400, errorCode: 'INVALID_ARGUMENT' });
    assert.deepEqual(classifyFcmResponse(401, null), { kind: 'failed', status: 401, errorCode: null });
    assert.deepEqual(classifyFcmResponse(503, undefined), { kind: 'failed', status: 503, errorCode: null });
  });
});

describe('summarizeOutcomes', () => {
  it('無効なトークンがあっても、失敗が無ければ 200 にすること（今回の本番の事象）', () => {
    const summary = summarizeOutcomes([{ kind: 'unregistered' }, { kind: 'sent' }, { kind: 'unregistered' }]);
    assert.deepEqual(summary, { sent: 1, unregistered: 2, failed: 0, httpStatus: 200 });
  });

  it('失敗が 1 件でもあれば 500 にすること', () => {
    const summary = summarizeOutcomes([{ kind: 'sent' }, { kind: 'failed', status: 503, errorCode: null }]);
    assert.deepEqual(summary, { sent: 1, unregistered: 0, failed: 1, httpStatus: 500 });
  });

  it('端末が無い場合は 200 にすること', () => {
    assert.deepEqual(summarizeOutcomes([]), { sent: 0, unregistered: 0, failed: 0, httpStatus: 200 });
  });
});
