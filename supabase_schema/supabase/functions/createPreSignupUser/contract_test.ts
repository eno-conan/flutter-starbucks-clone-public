// contract.ts のテスト
//
// 実行: cd supabase_schema && node --experimental-strip-types --test "supabase/functions/createPreSignupUser/*_test.ts"
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';

import {
  clientIp,
  emailRateLimitInput,
  emailRateLimitKey,
  generateToken,
  GLOBAL_RATE_LIMIT_INPUT,
  ipRateLimitKey,
  isTokenCollision,
  parseRequest,
  TOKEN_ALPHABET,
  TOKEN_BYTE_LIMIT,
  TOKEN_LENGTH,
} from './contract.ts';

describe('parseRequest', () => {
  it('正常なメールを受け付ける', () => {
    assert.deepEqual(parseRequest({ email: 'user@example.com' }), {
      ok: true,
      email: 'user@example.com',
    });
  });

  it('大文字を小文字にし、前後の空白を除く', () => {
    assert.deepEqual(parseRequest({ email: '  User.Name+Tag@Example.COM \n' }), {
      ok: true,
      email: 'user.name+tag@example.com',
    });
  });

  it('128 文字ちょうどは通り、129 文字は拒否する', () => {
    const domain = '@example.com';
    const ok = 'a'.repeat(128 - domain.length) + domain;
    const ng = 'a'.repeat(129 - domain.length) + domain;
    assert.equal(ok.length, 128);
    assert.equal(parseRequest({ email: ok }).ok, true);
    assert.equal(parseRequest({ email: ng }).ok, false);
  });

  it('不正な形式を拒否する', () => {
    for (const email of [
      '',
      '   ',
      'no-at-sign.example.com',
      'a@b',
      'a@b.c',
      'a b@example.com',
      '@example.com',
      'a@@example.com',
      'ユーザー@example.com',
    ]) {
      assert.equal(parseRequest({ email }).ok, false, email);
    }
  });

  it('型違い・null・配列・email なしを拒否する', () => {
    for (const body of [
      null,
      undefined,
      'user@example.com',
      42,
      [],
      [{ email: 'user@example.com' }],
      {},
      { email: null },
      { email: 123 },
      { email: ['user@example.com'] },
      { email: { a: 1 } },
    ]) {
      assert.equal(parseRequest(body).ok, false, JSON.stringify(body));
    }
  });
});

describe('generateToken', () => {
  it('32 桁で [a-zA-Z0-9] だけからなる', () => {
    for (let i = 0; i < 50; i++) {
      assert.match(generateToken(), /^[A-Za-z0-9]{32}$/);
    }
    assert.equal(TOKEN_LENGTH, 32);
  });

  it('棄却法: 248 以上のバイトは捨てる', () => {
    // 先頭 40 バイトは全て 248 以上（捨てられる）。次の 32 バイトだけが使われる
    const calls: number[] = [];
    const queue: Uint8Array[] = [
      new Uint8Array(32).fill(255),
      new Uint8Array(32).fill(248),
      new Uint8Array(32).fill(1), // 'B' が 32 個
    ];
    const token = generateToken((length) => {
      calls.push(length);
      return queue.shift() as Uint8Array;
    });
    assert.equal(token, 'B'.repeat(32));
    assert.equal(calls.length, 3);
  });

  it('247 は採用し、剰余で文字に写す', () => {
    assert.equal(TOKEN_BYTE_LIMIT, 248);
    const token = generateToken(() => new Uint8Array(32).fill(247));
    assert.equal(token, TOKEN_ALPHABET[247 % 62].repeat(32));
  });

  it('一部だけ捨てられても不足分を引き直して 32 桁になる', () => {
    let first = true;
    const token = generateToken((length) => {
      if (first) {
        first = false;
        const bytes = new Uint8Array(length).fill(0); // 'A'
        bytes[0] = 250; // 捨てる
        bytes[1] = 251; // 捨てる
        return bytes;
      }
      return new Uint8Array(length).fill(61); // '9'
    });
    assert.equal(token.length, 32);
    assert.equal(token, 'A'.repeat(30) + '9'.repeat(2));
  });

  it('複数回生成しても重複しない', () => {
    const tokens = new Set<string>();
    for (let i = 0; i < 1000; i++) tokens.add(generateToken());
    assert.equal(tokens.size, 1000);
  });
});

const headersOf = (h: Record<string, string>) => ({
  get: (name: string): string | null => h[name.toLowerCase()] ?? null,
});

describe('clientIp', () => {
  it('cf-connecting-ip を x-forwarded-for より優先する', () => {
    const r = clientIp(headersOf({
      'cf-connecting-ip': '203.0.113.7',
      'x-forwarded-for': '198.51.100.1, 203.0.113.7',
    }));
    assert.deepEqual(r, { ip: '203.0.113.7', source: 'cf-connecting-ip' });
  });

  it('cf-connecting-ip が無ければ x-forwarded-for の先頭を使う', () => {
    const r = clientIp(headersOf({ 'x-forwarded-for': ' 198.51.100.1 , 10.0.0.1' }));
    assert.deepEqual(r, { ip: '198.51.100.1', source: 'x-forwarded-for' });
  });

  it('どちらも無ければ unknown', () => {
    assert.deepEqual(clientIp(headersOf({})), { ip: 'unknown', source: 'unknown' });
    assert.deepEqual(clientIp(headersOf({ 'cf-connecting-ip': '  ' })), {
      ip: 'unknown',
      source: 'unknown',
    });
  });
});

describe('emailRateLimitKey', () => {
  it('+ 以降を除く', () => {
    assert.equal(emailRateLimitKey('user+a@example.com'), 'user@example.com');
    assert.equal(emailRateLimitKey('user+a+b@example.com'), 'user@example.com');
  });

  it('Gmail はドットも除き、googlemail.com を gmail.com に寄せる', () => {
    assert.equal(emailRateLimitKey('u.s.e.r+x@gmail.com'), 'user@gmail.com');
    assert.equal(emailRateLimitKey('us.er@googlemail.com'), 'user@gmail.com');
  });

  it('Gmail 以外のドットは残す（別のメールアドレスなので）', () => {
    assert.equal(emailRateLimitKey('u.ser@example.com'), 'u.ser@example.com');
  });

  it('別のメールアドレスは別のキーになる', () => {
    assert.notEqual(emailRateLimitKey('a@example.com'), emailRateLimitKey('b@example.com'));
  });
});

describe('レート制限のキー', () => {
  it('IP・メール・全体は互いに、checkEmailExists（生の IP のハッシュ）とも異なる名前空間', () => {
    const ip = '203.0.113.7';
    assert.equal(ipRateLimitKey(ip), 'pre_signup:ip:203.0.113.7');
    assert.equal(emailRateLimitInput('u.s+x@gmail.com'), 'pre_signup:email:us@gmail.com');
    assert.equal(GLOBAL_RATE_LIMIT_INPUT, 'pre_signup:global');
    assert.notEqual(ipRateLimitKey(ip), ip);
    assert.equal(
      new Set([ipRateLimitKey('x'), emailRateLimitInput('x@example.com'), GLOBAL_RATE_LIMIT_INPUT])
        .size,
      3,
    );
  });
});

describe('isTokenCollision', () => {
  it('23505 だけを衝突とみなす', () => {
    assert.equal(isTokenCollision('23505'), true);
    assert.equal(isTokenCollision('23514'), false);
    assert.equal(isTokenCollision(undefined), false);
    assert.equal(isTokenCollision(null), false);
  });
});
