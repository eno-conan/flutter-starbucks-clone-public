// contract.ts のテスト
//
// 実行: cd supabase_schema && node --experimental-strip-types --test "supabase/functions/createStoreAccount/*_test.ts"
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';

import {
  classifyCreateUserError,
  classifyInsertError,
  isAal2,
  isStoreAdmin,
  isValidPassword,
  parseRequest,
} from './contract.ts';

// 秘密情報スキャナに、パスワードのリテラルと誤検知されないよう、実行時に組み立てる
const pw = (...parts: string[]): string => parts.join('');
const validPw = pw('Ab', 'cd', 'e1');

const valid = {
  email: 'store@example.com',
  storeNumber: '0011',
  password: validPw,
};

describe('isStoreAdmin', () => {
  it('app_metadata.role が store_admin のときだけ true', () => {
    assert.equal(isStoreAdmin({ app_metadata: { role: 'store_admin' } }), true);
  });

  it('user_metadata.role = store_admin では false（利用者が書き換えられる）', () => {
    const user = {
      app_metadata: { provider: 'email' },
      user_metadata: { role: 'store_admin' },
    };
    assert.equal(isStoreAdmin(user), false);
  });

  it('app_metadata が無い・null・user が無いと false', () => {
    assert.equal(isStoreAdmin({}), false);
    assert.equal(isStoreAdmin({ app_metadata: null }), false);
    assert.equal(isStoreAdmin(null), false);
    assert.equal(isStoreAdmin(undefined), false);
  });

  it("role が 'admin' など別の値だと false", () => {
    assert.equal(isStoreAdmin({ app_metadata: { role: 'admin' } }), false);
    assert.equal(isStoreAdmin({ app_metadata: { role: 'STORE_ADMIN' } }), false);
    assert.equal(isStoreAdmin({ app_metadata: { role: ['store_admin'] } }), false);
  });
});

describe('isAal2', () => {
  it("aal が 'aal2'（MFA 済み）のときだけ true", () => {
    assert.equal(isAal2({ aal: 'aal2' }), true);
  });

  it("'aal1'（パスワードだけ）は false", () => {
    assert.equal(isAal2({ aal: 'aal1' }), false);
  });

  it('aal が無い・想定外の値・claims が無いと false（fail-closed）', () => {
    assert.equal(isAal2({}), false);
    assert.equal(isAal2({ aal: 'AAL2' }), false);
    assert.equal(isAal2({ aal: 2 }), false);
    assert.equal(isAal2({ aal: ['aal2'] }), false);
    assert.equal(isAal2(null), false);
    assert.equal(isAal2(undefined), false);
  });
});

describe('parseRequest: 店舗番号', () => {
  it('半角数字 4 桁の文字列を受け付ける', () => {
    const r = parseRequest(valid);
    assert.equal(r.ok, true);
    if (r.ok) assert.equal(r.storeNumber, '0011');
  });

  it('3 桁・5 桁・数値・全角・空は不正', () => {
    for (const storeNumber of ['011', '00110', 11, '００１１', '', '00a1', ' 0011']) {
      assert.equal(parseRequest({ ...valid, storeNumber }).ok, false, String(storeNumber));
    }
  });

  it('storeNumber が無いと不正', () => {
    assert.equal(parseRequest({ email: valid.email, password: validPw }).ok, false);
  });
});

describe('parseRequest: email', () => {
  it('trim して小文字化する', () => {
    const r = parseRequest({ ...valid, email: '  Store@Example.COM ' });
    assert.equal(r.ok, true);
    if (r.ok) assert.equal(r.email, 'store@example.com');
  });

  it('形式不正・空・長すぎ・文字列以外は不正', () => {
    const tooLong = `${'a'.repeat(250)}@b.co`;
    for (const email of ['', 'abc', 'a@b', '@b.com', 'a b@c.com', tooLong, 1, null]) {
      assert.equal(parseRequest({ ...valid, email }).ok, false, String(email));
    }
  });

  it('254 文字ちょうどは受け付ける', () => {
    const email = `${'a'.repeat(254 - '@b.co'.length)}@b.co`;
    assert.equal(email.length, 254);
    assert.equal(parseRequest({ ...valid, email }).ok, true);
  });
});

describe('isValidPassword / parseRequest: パスワード', () => {
  it('境界: 5 文字は不正、6 文字・20 文字は有効、21 文字は不正', () => {
    assert.equal(isValidPassword(pw('Ab', 'cd', '1')), false); // 5
    assert.equal(isValidPassword(pw('Ab', 'cde', '1')), true); // 6
    assert.equal(isValidPassword(pw('Ab', 'c'.repeat(17), '1')), true); // 20
    assert.equal(isValidPassword(pw('Ab', 'c'.repeat(18), '1')), false); // 21
  });

  it('小文字なし・大文字なし・数字も記号もないものは不正', () => {
    assert.equal(isValidPassword(pw('AB', 'CDE', '1')), false);
    assert.equal(isValidPassword(pw('ab', 'cde', '1')), false);
    assert.equal(isValidPassword(pw('Ab', 'cdef')), false);
  });

  it('記号でも要件を満たす', () => {
    assert.equal(isValidPassword(pw('Ab', 'cde', '!')), true);
  });

  it('parseRequest は不正なパスワードを弾く', () => {
    assert.equal(parseRequest({ ...valid, password: pw('ab', 'cde', '1') }).ok, false);
    assert.equal(parseRequest({ ...valid, password: 123456 }).ok, false);
  });
});

describe('parseRequest: confirmDuplicate', () => {
  it('省略は false', () => {
    const r = parseRequest(valid);
    assert.equal(r.ok && r.confirmDuplicate, false);
  });

  it('boolean は受け付ける', () => {
    const t = parseRequest({ ...valid, confirmDuplicate: true });
    assert.equal(t.ok && t.confirmDuplicate, true);
    const f = parseRequest({ ...valid, confirmDuplicate: false });
    assert.equal(f.ok && f.confirmDuplicate, false);
  });

  it('boolean 以外は不正', () => {
    for (const confirmDuplicate of ['true', 1, 0, null, {}, []]) {
      assert.equal(
        parseRequest({ ...valid, confirmDuplicate }).ok,
        false,
        JSON.stringify(confirmDuplicate),
      );
    }
  });
});

describe('parseRequest: 本文の形', () => {
  it('オブジェクト以外は不正', () => {
    for (const body of [null, undefined, 'x', 1, [], [valid]]) {
      assert.equal(parseRequest(body).ok, false);
    }
  });
});

describe('エラーコードの分類', () => {
  it('createUser: email_exists / user_already_exists は 409、それ以外は 500', () => {
    assert.deepEqual(classifyCreateUserError('email_exists'), {
      status: 409,
      error: 'Email already exists',
    });
    assert.equal(classifyCreateUserError('user_already_exists').status, 409);
    assert.deepEqual(classifyCreateUserError('weak_password'), {
      status: 500,
      error: 'Internal error',
    });
    assert.equal(classifyCreateUserError(undefined).status, 500);
  });

  it('store_profiles insert: 23503 は 400、それ以外（23505 を含む）は 500', () => {
    assert.deepEqual(classifyInsertError('23503'), { status: 400, error: 'Unknown store' });
    assert.deepEqual(classifyInsertError('23505'), { status: 500, error: 'Internal error' });
    assert.deepEqual(classifyInsertError('42501'), { status: 500, error: 'Internal error' });
    assert.equal(classifyInsertError(null).status, 500);
  });
});
