// 利用者ごとの回数制限（固定ではなくスライディングウィンドウ）
//
// 状態は Edge Function のインスタンス内メモリにだけ持つ。インスタンスが入れ替わると
// カウントは消え、複数のインスタンスで並列に処理される場合は合算されない。
// 「乱用の抑止」であり、費用の上限ではない。費用の上限は Anthropic Console の
// ワークスペース支出上限で別に設定する。

export class RateLimiter {
  readonly #maxRequests: number;
  readonly #windowMs: number;
  readonly #now: () => number;
  readonly #maxKeys: number;
  readonly #hits = new Map<string, number[]>();

  constructor(
    maxRequests: number,
    windowMs: number,
    now: () => number = Date.now,
    maxKeys = 10_000,
  ) {
    this.#maxRequests = maxRequests;
    this.#windowMs = windowMs;
    this.#now = now;
    this.#maxKeys = maxKeys;
  }

  /** 許可する場合は true を返し、今回のリクエストを記録する。上限に達していれば記録せず false */
  tryAcquire(key: string): boolean {
    const now = this.#now();
    const cutoff = now - this.#windowMs;
    const recent = (this.#hits.get(key) ?? []).filter((time) => time > cutoff);

    if (recent.length >= this.#maxRequests) {
      this.#hits.set(key, recent);
      return false;
    }

    recent.push(now);
    this.#hits.set(key, recent);
    if (this.#hits.size > this.#maxKeys) {
      this.#prune(cutoff);
    }
    return true;
  }

  // ウィンドウ内に記録が残っていない利用者を消す（メモリの増加を抑える）
  #prune(cutoff: number): void {
    for (const [key, times] of this.#hits) {
      if (times.every((time) => time <= cutoff)) {
        this.#hits.delete(key);
      }
    }
  }
}
