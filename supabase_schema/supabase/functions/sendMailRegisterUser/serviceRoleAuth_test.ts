// serviceRoleAuth.ts のテスト
//
// 実行（supabase_schema/ で）: node --experimental-strip-types --test "supabase/functions/sendMailRegisterUser/*_test.ts"
//
// ここで使うキーは、テスト用のダミーの文字列。本物のキーは書かない。
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';

import { extractBearerToken, isServiceRoleRequest, unauthorizedResponse } from './serviceRoleAuth.ts';

const b64url = (value: unknown): string => Buffer.from(JSON.stringify(value)).toString('base64url');
// 署名の無い JWT（claim だけ本物らしく見せた偽物）
const fakeJwt = (payload: unknown): string => `${b64url({ alg: 'none', typ: 'JWT' })}.${b64url(payload)}.`;

const DUMMY_KEY = 'test-dummy-key-0123456789';

describe('extractBearerToken', () => {
  it('Bearer の値を取り出すこと（大文字小文字・前後の空白は許す）', () => {
    assert.equal(extractBearerToken('Bearer abc'), 'abc');
    assert.equal(extractBearerToken('bearer abc'), 'abc');
    assert.equal(extractBearerToken('  Bearer   abc  '), 'abc');
  });

  it('形が違う入力では null を返すこと', () => {
    for (const value of [null, undefined, '', 'Bearer', 'Bearer ', 'Basic abc', 'abc', 'Bearer a b']) {
      assert.equal(extractBearerToken(value), null, String(value));
    }
  });
});

describe('isServiceRoleRequest', () => {
  it('期待するキーと完全一致する Bearer だけを許可すること', async () => {
    assert.equal(await isServiceRoleRequest(`Bearer ${DUMMY_KEY}`, DUMMY_KEY), true);
  });

  it('公開の anon キーの JWT は拒否すること', async () => {
    const anon = fakeJwt({ role: 'anon' });
    assert.equal(await isServiceRoleRequest(`Bearer ${anon}`, DUMMY_KEY), false);
  });

  it('role を service_role と偽った JWT も拒否すること（claim は信用しない）', async () => {
    const forged = fakeJwt({ role: 'service_role' });
    assert.equal(await isServiceRoleRequest(`Bearer ${forged}`, DUMMY_KEY), false);
    assert.equal(await isServiceRoleRequest(`Bearer ${forged}sig`, DUMMY_KEY), false);
  });

  it('1 文字違い・前方一致・後ろに付加したキーは拒否すること', async () => {
    assert.equal(await isServiceRoleRequest(`Bearer ${DUMMY_KEY.slice(0, -1)}x`, DUMMY_KEY), false);
    assert.equal(await isServiceRoleRequest(`Bearer ${DUMMY_KEY.slice(0, -1)}`, DUMMY_KEY), false);
    assert.equal(await isServiceRoleRequest(`Bearer ${DUMMY_KEY}x`, DUMMY_KEY), false);
  });

  it('ヘッダーが無い・壊れている場合は拒否すること', async () => {
    assert.equal(await isServiceRoleRequest(null, DUMMY_KEY), false);
    assert.equal(await isServiceRoleRequest(undefined, DUMMY_KEY), false);
    assert.equal(await isServiceRoleRequest('', DUMMY_KEY), false);
    assert.equal(await isServiceRoleRequest(DUMMY_KEY, DUMMY_KEY), false); // Bearer が付いていない
  });

  it('期待するキーが未設定・空のときは、誰も通さないこと（拒否側に倒す）', async () => {
    assert.equal(await isServiceRoleRequest('Bearer x', undefined), false);
    assert.equal(await isServiceRoleRequest('Bearer x', ''), false);
    assert.equal(await isServiceRoleRequest('Bearer ', ''), false);
    assert.equal(await isServiceRoleRequest(null, undefined), false);
  });
});

describe('unauthorizedResponse', () => {
  it('401 を返し、本文に理由の詳細を含めないこと', async () => {
    const res = unauthorizedResponse();
    assert.equal(res.status, 401);
    assert.equal(res.headers.get('Content-Type'), 'application/json');
    assert.deepEqual(await res.json(), { error: 'Unauthorized' });
  });
});
