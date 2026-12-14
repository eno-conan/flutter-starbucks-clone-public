const { execFileSync, execSync } = require('child_process');
const path = require('path');
const { Pool } = require('pg');

/**
 * ローカル DB の Vault に、Database Webhook 用の値を登録する（Issue #1188）。
 *
 * Webhook 相当のトリガー（invoke_edge_function_webhook）は、Vault の次の 2 つを読んで
 * Edge Function を呼ぶ。`supabase db reset` で Vault は空に戻るため、リセットのたびに登録し直す。
 *   - supabase_url      : DB コンテナから Edge Function に届く URL
 *   - service_role_key  : `supabase status` が表示するローカルのキー（値は出力しない）
 *
 * 本番・preview branch では使わない（ダッシュボードの SQL Editor で登録する。
 * 手順は supabase/functions/README.md の「Database Webhooksの設定」）。
 *
 * 実行: `npm run db:restore:vault`（`npm run db:reset` に含まれる）
 * 環境変数（任意）:
 *   LOCAL_EDGE_URL          既定 http://api.supabase.internal:8000
 *   SERVICE_ROLE_KEY        指定すれば `supabase status` を呼ばない
 *   DATABASE_URL / DB_HOST / DB_PORT / DB_USER / DB_PASSWORD / DB_NAME（restoreStorage 等と同じ）
 */

const supabaseDir = path.join(__dirname, '..');

/** `supabase status -o env` の出力から KEY="value" を読む（値は返すだけで、表示しない） */
function readServiceRoleKey() {
    if (process.env.SERVICE_ROLE_KEY) {
        return process.env.SERVICE_ROLE_KEY;
    }
    const options = { cwd: supabaseDir, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] };
    // Windows の npx は npx.cmd で、Node は .cmd を shell 経由でしか起動できない（render-er-diagrams.js と同じ）。
    // 引数は固定で空白を含まないので、1 本の文字列で渡してよい
    const output = process.platform === 'win32'
        ? execSync('npx.cmd supabase status -o env', options)
        : execFileSync('npx', ['supabase', 'status', '-o', 'env'], options);
    const line = output.split('\n').find((l) => l.startsWith('SERVICE_ROLE_KEY='));
    if (!line) {
        throw new Error('supabase status の出力に SERVICE_ROLE_KEY がありません。`npm run start` で起動しているか確認してください');
    }
    return line.slice('SERVICE_ROLE_KEY='.length).replace(/^"|"$/g, '');
}

/** 同名があれば更新、無ければ作成（vault.secrets は name が一意） */
async function upsertVaultSecret(client, name, value) {
    const found = await client.query('SELECT id FROM vault.secrets WHERE name = $1', [name]);
    if (found.rowCount > 0) {
        await client.query('SELECT vault.update_secret($1, $2)', [found.rows[0].id, value]);
        return 'updated';
    }
    await client.query('SELECT vault.create_secret($1, $2)', [value, name]);
    return 'created';
}

async function main() {
    const dbHost = process.env.DB_HOST || '127.0.0.1';
    const dbPort = process.env.DB_PORT || 54322;
    const dbUser = process.env.DB_USER || 'postgres';
    const dbPassword = process.env.DB_PASSWORD || 'postgres';
    const dbName = process.env.DB_NAME || 'postgres';
    const dbUrl = process.env.DATABASE_URL ||
        `postgresql://${dbUser}:${dbPassword}@${dbHost}:${dbPort}/${dbName}`;

    // 本番・共有 DB に向けたまま実行すると、supabase_url（月次アーカイブも使う）と
    // service_role_key をローカルの値で上書きしてしまう。ローカル以外には書かない
    const host = new URL(dbUrl).hostname;
    if (!['127.0.0.1', 'localhost', '::1', '[::1]'].includes(host)) {
        throw new Error(`接続先 ${host} はローカルではありません。このスクリプトはローカル DB 専用です`);
    }

    const edgeUrl = process.env.LOCAL_EDGE_URL || 'http://api.supabase.internal:8000';
    const serviceRoleKey = readServiceRoleKey();

    const pool = new Pool({ connectionString: dbUrl });
    try {
        const urlResult = await upsertVaultSecret(pool, 'supabase_url', edgeUrl);
        const keyResult = await upsertVaultSecret(pool, 'service_role_key', serviceRoleKey);
        console.log(`Vault: supabase_url=${urlResult}, service_role_key=${keyResult}`);
    } finally {
        await pool.end();
    }
}

if (require.main === module) {
    main().catch((error) => {
        console.error('Vault の登録に失敗しました:', error.message);
        process.exit(1);
    });
}

module.exports = { upsertVaultSecret };
