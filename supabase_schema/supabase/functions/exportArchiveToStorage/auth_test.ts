// auth.ts のテスト
//
// 実行: node --experimental-strip-types --test auth_test.ts
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';

import { decide, parseAuthMode, SECRET_HEADER, verifySecret } from './auth.ts';

describe('parseAuthMode', () => {
  it("'enforce' と明示されたときだけ強制にすること", () => {
    assert.equal(parseAuthMode('enforce'), 'enforce');
    assert.equal(parseAuthMode(' Enforce '), 'enforce');
  });

  it('未設定・空・それ以外は monitor にすること（設定漏れで月次のジョブを止めない）', () => {
    for (const value of [undefined, '', 'monitor', 'on', 'true', 'enforced']) {
      assert.equal(parseAuthMode(value), 'monitor', String(value));
    }
  });
});

describe('verifySecret', () => {
  it('一致すれば valid にすること', async () => {
    assert.equal(await verifySecret('s3cret-value', 's3cret-value'), 'valid');
  });

  it('一致しなければ invalid にすること（長さが違う場合も）', async () => {
    assert.equal(await verifySecret('s3cret-valuX', 's3cret-value'), 'invalid');
    assert.equal(await verifySecret('s3cret', 's3cret-value'), 'invalid');
    assert.equal(await verifySecret('s3cret-value-and-more', 's3cret-value'), 'invalid');
  });

  it('ヘッダーが無い・空なら missing にすること', async () => {
    assert.equal(await verifySecret(null, 's3cret-value'), 'missing');
    assert.equal(await verifySecret('', 's3cret-value'), 'missing');
  });

  it('関数側にシークレットが無い・空なら not_configured にすること', async () => {
    assert.equal(await verifySecret('anything', undefined), 'not_configured');
    assert.equal(await verifySecret('anything', ''), 'not_configured');
    // 両方空でも「一致した」と見なさない
    assert.equal(await verifySecret('', ''), 'not_configured');
    assert.equal(await verifySecret(null, undefined), 'not_configured');
  });

  it('ヘッダー名は小文字の x-export-secret であること', () => {
    assert.equal(SECRET_HEADER, 'x-export-secret');
  });
});

describe('decide (monitor)', () => {
  it('何が来ても通すこと', () => {
    for (const verdict of ['valid', 'invalid', 'missing', 'not_configured'] as const) {
      for (const method of ['POST', 'GET']) {
        const decision = decide({ mode: 'monitor', method, verdict });
        assert.equal(decision.allow, true, `${verdict} ${method}`);
        assert.equal(decision.status, 200);
      }
    }
  });

  it('認証されていれば、拒否していた理由は残さないこと', () => {
    assert.equal(decide({ mode: 'monitor', method: 'POST', verdict: 'valid' }).wouldReject, undefined);
  });

  it('enforce なら拒否していた理由をログ用に返すこと', () => {
    assert.equal(
      decide({ mode: 'monitor', method: 'POST', verdict: 'missing' }).wouldReject,
      'secret_missing',
    );
    assert.equal(
      decide({ mode: 'monitor', method: 'POST', verdict: 'invalid' }).wouldReject,
      'secret_invalid',
    );
    assert.equal(
      decide({ mode: 'monitor', method: 'POST', verdict: 'not_configured' }).wouldReject,
      'secret_not_configured',
    );
    assert.equal(
      decide({ mode: 'monitor', method: 'GET', verdict: 'valid' }).wouldReject,
      'method_not_allowed',
    );
  });
});

describe('decide (enforce)', () => {
  it('認証された POST だけ通すこと', () => {
    assert.deepEqual(decide({ mode: 'enforce', method: 'POST', verdict: 'valid' }), {
      allow: true,
      status: 200,
    });
  });

  it('シークレットが無い・違う場合は 401 にすること', () => {
    for (const verdict of ['missing', 'invalid'] as const) {
      const decision = decide({ mode: 'enforce', method: 'POST', verdict });
      assert.equal(decision.allow, false);
      assert.equal(decision.status, 401);
    }
  });

  it('関数側にシークレットが無い場合は、通さずに 500 にすること（設定漏れは拒否側に倒す）', () => {
    const decision = decide({ mode: 'enforce', method: 'POST', verdict: 'not_configured' });
    assert.equal(decision.allow, false);
    assert.equal(decision.status, 500);
  });

  it('認証されていても POST 以外は 405 にすること', () => {
    const decision = decide({ mode: 'enforce', method: 'GET', verdict: 'valid' });
    assert.equal(decision.allow, false);
    assert.equal(decision.status, 405);
  });

  it('未認証の相手には、メソッドの可否ではなく 401 を返すこと', () => {
    assert.equal(decide({ mode: 'enforce', method: 'GET', verdict: 'missing' }).status, 401);
  });

  it('拒否の本文に理由の詳細を含めないこと', () => {
    assert.equal(decide({ mode: 'enforce', method: 'POST', verdict: 'invalid' }).error, 'Unauthorized');
  });
});
