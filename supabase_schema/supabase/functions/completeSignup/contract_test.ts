// contract.ts のテスト
//
// 実行: cd supabase_schema && node --experimental-strip-types --test "supabase/functions/completeSignup/*_test.ts"
import assert from 'node:assert/strict';
import { describe, it } from 'node:test';

import { isEmailExists, isUsable, isValidPassword, parseRequest } from './contract.ts';

const token = 'abcDEF123456abcDEF123456abcDEF12';

// 秘密情報スキャナ（GitGuardian）に、パスワードのリテラルと誤検知されないよう、実行時に組み立てる
const pw = (...parts: string[]): string => parts.join('');
const validPw = pw('Ab', 'cd', 'e1');

describe('isValidPassword', () => {
  it('小文字・大文字・数字を含む 6〜20 文字を受け付ける', () => {
    assert.equal(isValidPassword(validPw), true);
    assert.equal(isValidPassword(pw('Ab', 'c'.repeat(8), '1'.repeat(10))), true);
    assert.equal(isValidPassword(pw('Ab', 'cde', '!')), true);
  });

  it('長さが範囲外なら拒否する', () => {
    assert.equal(isValidPassword(pw('Ab', 'cd', '1').slice(0, 5)), false);
    assert.equal(isValidPassword(pw('Ab', 'c'.repeat(9), '1'.repeat(10))), false);
  });

  it('小文字・大文字・数字または記号のどれかが欠けたら拒否する', () => {
    assert.equal(isValidPassword(pw('AB', 'CD', 'E1')), false);
    assert.equal(isValidPassword(pw('ab', 'cd', 'e1')), false);
    assert.equal(isValidPassword(pw('Ab', 'cd', 'ef')), false);
  });
});

describe('parseRequest', () => {
  it('正常なリクエストを受け付ける', () => {
    assert.deepEqual(parseRequest({ token, password: validPw }), {
      ok: true,
      token,
      password: validPw,
    });
  });

  it('メールアドレスの指定は結果に含めない', () => {
    const r = parseRequest({ token, password: validPw, email: 'victim@example.com' });
    assert.deepEqual(r, { ok: true, token, password: validPw });
  });

  it('トークンの形式が不正なら拒否する', () => {
    assert.equal(parseRequest({ token: 'short', password: validPw }).ok, false);
    assert.equal(parseRequest({ token: 'a'.repeat(65), password: validPw }).ok, false);
    assert.equal(parseRequest({ token: 'abc def123456', password: validPw }).ok, false);
    assert.equal(parseRequest({ token: 123456, password: validPw }).ok, false);
  });

  it('パスワードが要件を満たさないなら拒否する', () => {
    assert.equal(parseRequest({ token, password: pw('ab', 'cd', 'ef') }).ok, false);
    assert.equal(parseRequest({ token, password: 12345678 }).ok, false);
  });

  it('オブジェクト以外を拒否する', () => {
    for (const body of [null, undefined, 'x', 1, [], [token]]) {
      assert.equal(parseRequest(body).ok, false);
    }
  });
});

describe('parseRequest: 会員情報（profile / mailSettings）', () => {
  const now = new Date('2026-10-28T00:00:00Z');
  const profile = {
    birthday: '1990-01-01',
    sex: 1,
    teleNum: '09012345678',
    postalCode: '150-0001',
    prefectureId: 13,
    address1: '渋谷区',
    address2: '1-2-3',
  };
  const mailSettings = {
    isSendRelatedRewards: true,
    isSendAdvanceProductAnnounce: false,
    isHtmlMail: true,
  };
  const parse = (extra: Record<string, unknown>) =>
    parseRequest({ token, password: validPw, ...extra }, now);

  it('2 つとも指定すると、DB の列名に変換した値を返す', () => {
    assert.deepEqual(parse({ profile, mailSettings }), {
      ok: true,
      token,
      password: validPw,
      member: {
        profile: {
          birthday: '1990-01-01',
          sex: 1,
          tele_num: '09012345678',
          postal_code: '150-0001',
          prefecture_id: 13,
          address1: '渋谷区',
          address2: '1-2-3',
        },
        mailSettings: {
          is_send_related_rewards: true,
          is_send_advance_product_announce: false,
          is_html_mail: true,
        },
      },
    });
  });

  it('userId の指定は結果に含めない（アカウントの ID はサーバーが決める）', () => {
    const r = parse({
      profile: { ...profile, userId: 'victim', user_id: 'victim' },
      mailSettings: { ...mailSettings, userId: 'victim' },
    });
    assert.equal(r.ok, true);
    assert.equal(JSON.stringify(r).includes('victim'), false);
  });

  it('住所の任意項目は、省略・null・空文字を null にする', () => {
    const { address1: _a1, address2: _a2, ...withoutAddress } = profile;
    for (const p of [withoutAddress, { ...withoutAddress, address1: null, address2: '' }]) {
      const r = parse({ profile: p, mailSettings });
      assert.equal(r.ok, true);
      if (r.ok) {
        assert.equal(r.member?.profile.address1, null);
        assert.equal(r.member?.profile.address2, null);
      }
    }
  });

  it('片方だけの指定は拒否する', () => {
    assert.equal(parse({ profile }).ok, false);
    assert.equal(parse({ mailSettings }).ok, false);
    assert.equal(parse({ profile: null, mailSettings }).ok, false);
  });

  it('生年月日が不正なら拒否する（形式・実在しない日付・未来・古すぎる）', () => {
    for (const birthday of ['19900101', '1990-1-1', '1990-02-30', '2026-10-29', '1899-12-31', 19900101]) {
      assert.equal(parse({ profile: { ...profile, birthday }, mailSettings }).ok, false, String(birthday));
    }
    assert.equal(parse({ profile: { ...profile, birthday: '2026-10-28' }, mailSettings }).ok, true);
  });

  it('性別は 0〜3 の整数だけ受け付ける', () => {
    for (const sex of [-1, 4, 1.5, '1', null]) {
      assert.equal(parse({ profile: { ...profile, sex }, mailSettings }).ok, false, String(sex));
    }
    for (const sex of [0, 1, 2, 3]) {
      assert.equal(parse({ profile: { ...profile, sex }, mailSettings }).ok, true, String(sex));
    }
  });

  it('電話番号は 12 桁以内の数字だけ受け付ける', () => {
    for (const teleNum of ['', '090-1234-5678', '1'.repeat(13), 9012345678]) {
      assert.equal(parse({ profile: { ...profile, teleNum }, mailSettings }).ok, false, String(teleNum));
    }
  });

  it('郵便番号は NNN-NNNN だけ受け付ける', () => {
    for (const postalCode of ['', '1500001', '150-001', '150-00011', 1500001]) {
      assert.equal(parse({ profile: { ...profile, postalCode }, mailSettings }).ok, false, String(postalCode));
    }
  });

  it('都道府県 ID は 1〜47 の整数だけ受け付ける', () => {
    for (const prefectureId of [0, 48, 1.5, '13', null]) {
      assert.equal(parse({ profile: { ...profile, prefectureId }, mailSettings }).ok, false, String(prefectureId));
    }
  });

  it('住所が長すぎる・文字列でないなら拒否する', () => {
    assert.equal(parse({ profile: { ...profile, address1: 'a'.repeat(201) }, mailSettings }).ok, false);
    assert.equal(parse({ profile: { ...profile, address2: 123 }, mailSettings }).ok, false);
    assert.equal(parse({ profile: { ...profile, address1: 'a'.repeat(200) }, mailSettings }).ok, true);
  });

  it('DB に保存できない文字（NUL・孤立サロゲート）を含む住所は拒否する', () => {
    for (const bad of ['\u0000', 'a\u0000b', '\ud800', 'x\udc00y']) {
      assert.equal(parse({ profile: { ...profile, address1: bad }, mailSettings }).ok, false, JSON.stringify(bad));
      assert.equal(parse({ profile: { ...profile, address2: bad }, mailSettings }).ok, false, JSON.stringify(bad));
    }
  });

  it('改行・タブ・絵文字（サロゲートペア）など、保存できる文字は受け付ける', () => {
    for (const ok of ['1-2-3\n4F', 'a\tb', '渋谷区😀']) {
      assert.equal(parse({ profile: { ...profile, address1: ok }, mailSettings }).ok, true, JSON.stringify(ok));
    }
  });

  it('メール設定は 3 つとも boolean が必要', () => {
    assert.equal(parse({ profile, mailSettings: { ...mailSettings, isHtmlMail: 1 } }).ok, false);
    assert.equal(parse({ profile, mailSettings: { isSendRelatedRewards: true } }).ok, false);
    assert.equal(parse({ profile, mailSettings: 'x' }).ok, false);
  });

  it('profile がオブジェクトでないなら拒否する', () => {
    for (const p of ['x', 1, [], true]) {
      assert.equal(parse({ profile: p, mailSettings }).ok, false);
    }
  });
});

describe('isUsable', () => {
  const now = new Date('2026-10-26T10:00:00Z');

  it('期限内なら使える', () => {
    assert.equal(isUsable('2026-10-26T10:00:01Z', now), true);
  });

  it('期限ちょうど・期限切れは使えない', () => {
    assert.equal(isUsable('2026-10-26T10:00:00Z', now), false);
    assert.equal(isUsable('2026-10-26T09:59:59Z', now), false);
  });

  it('解釈できない値は使えない', () => {
    assert.equal(isUsable('not-a-date', now), false);
  });
});

describe('isEmailExists', () => {
  it('登録済みを示すコードだけ true', () => {
    assert.equal(isEmailExists('email_exists'), true);
    assert.equal(isEmailExists('user_already_exists'), true);
    assert.equal(isEmailExists('weak_password'), false);
    assert.equal(isEmailExists(null), false);
    assert.equal(isEmailExists(undefined), false);
  });
});
