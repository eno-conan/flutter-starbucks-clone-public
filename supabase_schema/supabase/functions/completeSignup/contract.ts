// completeSignup の純粋ロジック（Deno 固有 API に依存しない）。
// index.ts から使い、node:test でもそのまま実行できる（contract_test.ts）。

/** 登録用 URL のトークン検証（lib の DeepLink と同じ: 6〜64 文字の半角英数字・ハイフン・アンダースコア） */
export const TOKEN_PATTERN = /^[A-Za-z0-9_-]{6,64}$/;

/** アプリの本登録画面と同じパスワード要件（6〜20 文字） */
export const PASSWORD_MIN_LENGTH = 6;
export const PASSWORD_MAX_LENGTH = 20;

/** user_profile_details に保存する値（user_id は含めない。サーバーが作成したアカウントの ID を使う） */
export type MemberProfile = {
  birthday: string;
  sex: number;
  tele_num: string;
  postal_code: string;
  prefecture_id: number;
  address1: string | null;
  address2: string | null;
};

/** user_mail_settings に保存する値（user_id は含めない） */
export type MemberMailSettings = {
  is_send_related_rewards: boolean;
  is_send_advance_product_announce: boolean;
  is_html_mail: boolean;
};

export type MemberInfo = {
  profile: MemberProfile;
  mailSettings: MemberMailSettings;
};

/** member が無いのは旧アプリ（token と password だけを送る）。その場合、保存はクライアントが行う */
export type ParseResult =
  | { ok: true; token: string; password: string; member?: MemberInfo }
  | { ok: false };

const ADDRESS_MAX_LENGTH = 200;
const PREFECTURE_ID_MAX = 47;
const BIRTHDAY_MIN_YEAR = 1900;

/**
 * パスワードの要件: 6〜20 文字で、小文字・大文字・（数字または記号）をそれぞれ 1 文字以上含む。
 * 画面（signup.dart）の検証と同じ。サーバー側でも強制する。
 */
export function isValidPassword(password: string): boolean {
  if (
    password.length < PASSWORD_MIN_LENGTH ||
    password.length > PASSWORD_MAX_LENGTH
  ) {
    return false;
  }
  return /[a-z]/.test(password) && /[A-Z]/.test(password) &&
    /[^A-Za-z]/.test(password);
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

/** 'YYYY-MM-DD' で、実在する日付で、1900 年以降かつ今日以前 */
function isValidBirthday(value: unknown, now: Date): value is string {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) {
    return false;
  }
  const [y, m, d] = value.split('-').map(Number);
  const date = new Date(Date.UTC(y, m - 1, d));
  const exists = date.getUTCFullYear() === y && date.getUTCMonth() === m - 1 &&
    date.getUTCDate() === d;
  return exists && y >= BIRTHDAY_MIN_YEAR && date.getTime() <= now.getTime();
}

/**
 * DB の text 列に保存できる文字列か。NUL と、孤立サロゲート（不正な UTF-16）は保存できない。
 * 検証を通った値が DB で拒否されると、会員情報の保存の失敗 → アカウントの作成と削除、の繰り返しを
 * 有効なトークン 1 つで起こせる（Issue #1096 のセキュリティレビュー）。DB が拒否する値はここで弾く。
 */
function isStorableText(value: string): boolean {
  return !value.includes('\u0000') && value.isWellFormed();
}

/** 住所の任意項目。未指定・null・空文字は null、文字列は上限まで。それ以外は不正（undefined） */
function parseOptionalAddress(value: unknown): string | null | undefined {
  if (value === undefined || value === null || value === '') {
    return null;
  }
  if (
    typeof value !== 'string' || value.length > ADDRESS_MAX_LENGTH ||
    !isStorableText(value)
  ) {
    return undefined;
  }
  return value;
}

function parseProfile(value: unknown, now: Date): MemberProfile | null {
  if (!isRecord(value)) {
    return null;
  }
  const { birthday, sex, teleNum, postalCode, prefectureId } = value;
  const address1 = parseOptionalAddress(value.address1);
  const address2 = parseOptionalAddress(value.address2);
  if (
    !isValidBirthday(birthday, now) ||
    typeof sex !== 'number' || !Number.isInteger(sex) || sex < 0 || sex > 3 ||
    typeof teleNum !== 'string' || !/^\d{1,12}$/.test(teleNum) ||
    typeof postalCode !== 'string' || !/^\d{3}-\d{4}$/.test(postalCode) ||
    typeof prefectureId !== 'number' || !Number.isInteger(prefectureId) ||
    prefectureId < 1 || prefectureId > PREFECTURE_ID_MAX ||
    address1 === undefined || address2 === undefined
  ) {
    return null;
  }
  return {
    birthday,
    sex,
    tele_num: teleNum,
    postal_code: postalCode,
    prefecture_id: prefectureId,
    address1,
    address2,
  };
}

function parseMailSettings(value: unknown): MemberMailSettings | null {
  if (!isRecord(value)) {
    return null;
  }
  const { isSendRelatedRewards, isSendAdvanceProductAnnounce, isHtmlMail } = value;
  if (
    typeof isSendRelatedRewards !== 'boolean' ||
    typeof isSendAdvanceProductAnnounce !== 'boolean' ||
    typeof isHtmlMail !== 'boolean'
  ) {
    return null;
  }
  return {
    is_send_related_rewards: isSendRelatedRewards,
    is_send_advance_product_announce: isSendAdvanceProductAnnounce,
    is_html_mail: isHtmlMail,
  };
}

/**
 * req.json().catch(() => null) の結果を検証する。
 * profile と mailSettings は、2 つとも指定するか、2 つとも省略する（片方だけは不正）。
 */
export function parseRequest(body: unknown, now: Date = new Date()): ParseResult {
  if (!isRecord(body)) {
    return { ok: false };
  }
  const { token, password, profile, mailSettings } = body;
  if (typeof token !== 'string' || !TOKEN_PATTERN.test(token)) {
    return { ok: false };
  }
  if (typeof password !== 'string' || !isValidPassword(password)) {
    return { ok: false };
  }
  if (profile === undefined && mailSettings === undefined) {
    return { ok: true, token, password };
  }
  const parsedProfile = parseProfile(profile, now);
  const parsedMailSettings = parseMailSettings(mailSettings);
  if (parsedProfile === null || parsedMailSettings === null) {
    return { ok: false };
  }
  return {
    ok: true,
    token,
    password,
    member: { profile: parsedProfile, mailSettings: parsedMailSettings },
  };
}

/** pre_signup_users の行が、今も使えるか（expires_at が現在時刻より後） */
export function isUsable(expiresAt: string, now: Date = new Date()): boolean {
  const t = Date.parse(expiresAt);
  return Number.isFinite(t) && t > now.getTime();
}

/** GoTrue admin API が、登録済みメールに返すエラーコード */
export function isEmailExists(code: string | null | undefined): boolean {
  return code === 'email_exists' || code === 'user_already_exists';
}
