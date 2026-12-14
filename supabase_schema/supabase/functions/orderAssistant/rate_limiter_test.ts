// rate_limiter.ts のテスト
//
// 実行: node --experimental-strip-types --test rate_limiter_test.ts
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';

import { RateLimiter } from './rate_limiter.ts';

describe('RateLimiter', () => {
  it('上限までは許可し、超えたら拒否すること', () => {
    const limiter = new RateLimiter(2, 1000, () => 0);

    assert.equal(limiter.tryAcquire('user-a'), true);
    assert.equal(limiter.tryAcquire('user-a'), true);
    assert.equal(limiter.tryAcquire('user-a'), false);
  });

  it('利用者ごとに数えること', () => {
    const limiter = new RateLimiter(1, 1000, () => 0);

    assert.equal(limiter.tryAcquire('user-a'), true);
    assert.equal(limiter.tryAcquire('user-b'), true);
    assert.equal(limiter.tryAcquire('user-a'), false);
  });

  it('ウィンドウを過ぎた記録は数えないこと', () => {
    let now = 0;
    const limiter = new RateLimiter(1, 1000, () => now);

    assert.equal(limiter.tryAcquire('user-a'), true);
    now = 999;
    assert.equal(limiter.tryAcquire('user-a'), false);
    now = 1001;
    assert.equal(limiter.tryAcquire('user-a'), true);
  });

  it('拒否したリクエストは記録しないこと（拒否され続けても再開できる）', () => {
    let now = 0;
    const limiter = new RateLimiter(1, 1000, () => now);

    assert.equal(limiter.tryAcquire('user-a'), true);
    for (now = 100; now < 900; now += 100) {
      assert.equal(limiter.tryAcquire('user-a'), false);
    }
    now = 1001;
    assert.equal(limiter.tryAcquire('user-a'), true);
  });

  it('利用者数が上限を超えても動作し、古い利用者は消えること', () => {
    let now = 0;
    const limiter = new RateLimiter(1, 1000, () => now, 3);

    for (let i = 0; i < 3; i++) {
      assert.equal(limiter.tryAcquire(`old-${i}`), true);
    }
    now = 5000;
    assert.equal(limiter.tryAcquire('new-1'), true);
    assert.equal(limiter.tryAcquire('new-2'), true);
    // 古い利用者はウィンドウ外なので、再び許可される
    assert.equal(limiter.tryAcquire('old-0'), true);
  });
});
