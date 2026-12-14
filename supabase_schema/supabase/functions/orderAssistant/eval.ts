// 発話解釈の評価（Edge Function 版・Claude）
//
// 評価データは同じディレクトリの eval_cases.json。
// リクエストは本番の Edge Function と同じ関数（parseRequest / buildMessageParams /
// sanitizeInterpretation）で組み立て・正規化するため、評価した条件と本番の条件がずれない。
// HTTP / 認証 / 回数制限は通さず Anthropic API を直接呼ぶ。
//
// 使い方（Node 22.6 以上。SDK はこのディレクトリの上位の node_modules に入れる）:
//   cd supabase_schema && npm install --no-save @anthropic-ai/sdk
//   cd supabase/functions/orderAssistant
//   node --experimental-strip-types eval.ts --dry-run                    # API を呼ばない（費用ゼロ）
//   ANTHROPIC_API_KEY=... node --experimental-strip-types eval.ts        # 最も安い既定のモデルで全件
//   ANTHROPIC_API_KEY=... node --experimental-strip-types eval.ts --model claude-sonnet-5-5
//   ... eval.ts --only question          # タグで絞る（baseline / safety / undo など）
//   ... eval.ts --judge                  # reply の自然さを別のモデルで採点（任意。合否の基準には含めない）
//   ... eval.ts --ask "お茶ってどんな商品がある？" [--draft '{"product":"モカ"}'] [--history '[{"role":"user","text":"..."}]']
//   ... eval.ts --chat                   # 対話で試す（/help で操作を表示）
//
// 費用を抑える進め方: 既定の最も安いモデルから始め、基準を満たしたら大きいモデルは試さない。
// --budget-usd を超えたら途中で止める（既定 $1。judge の費用も含む）。--only / --limit で件数を絞れる。
//
// 全件実行（dataset モード）では、呼び出し失敗（タイムアウト・一時エラー）を1回だけ再試行してから失敗にする。
// 再試行したケースは結果に retried / firstError を残し、遅延は成功した試行のものを使う。
// 返信規則に違反して捨てられた reply は、原因を調べられるよう結果 JSON の rawReply に残す（本番のログには出さない）。
//
// 全件評価のターミナルには進捗ゲージ（消化ケース数 / 全ケース数）と完了時の数行だけを出す。
// ケースごとの結果・要約・合格基準の判定などの詳細は、supabase_schema/supabase/functions/orderAssistant/eval_logs/ の
// yyyyMMdd-HHmmss.log（ローカル時刻）にケースごとに追記する（途中で落ちても、それまでの結果が残る）。
// --ask / --chat / --dry-run の出力は従来どおり。
//
// 結果は同じディレクトリの eval_results/ に JSON で保存する（コミットしない）。
// safety タグのケースが1件でも失敗したら終了コード 1、予算で止めたら 2 を返す。
import type Anthropic from '@anthropic-ai/sdk';
import { appendFile, mkdir, readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import process from 'node:process';
import { createInterface } from 'node:readline/promises';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';

import {
  buildMessageParams,
  MAX_HISTORY_ENTRIES,
  parseRequest,
  promptVersion,
  replyDropReasons,
  sanitizeInterpretation,
} from './contract.ts';
import type {
  HistoryEntry,
  ModelCallOptions,
  OrderAssistantRequest,
  OrderInterpretation,
  ReplyDropReason,
} from './contract.ts';
import {
  applyToDraft,
  buildJudgeMessage,
  callWithRetry,
  DEFAULT_JUDGE_RUNS,
  describeError,
  describeTurn,
  estimateCostUsd,
  evaluateGate,
  formatAppCompensated,
  isAppCompensated,
  JUDGE_SCHEMA,
  JUDGE_SYSTEM_PROMPT,
  judgeCaseResult,
  logFileName,
  parseDataset,
  parseJudgeOutput,
  renderProgressGauge,
  scoreInterpretation,
  shouldPrintPlainProgress,
  summarize,
  summarizeJudge,
} from './eval_core.ts';
import type { EvalCase, EvalCaseResult, EvalDataset, TokenUsage } from './eval_core.ts';

// 最も安いモデル。基準を満たすかをまず確かめ、足りなければ大きいモデルを試す
const DEFAULT_MODEL = 'claude-haiku-5-5';

// judge の既定のモデル（採点は評価対象より強いモデルで行う）
const DEFAULT_JUDGE_MODEL = 'claude-sonnet-5-5';

// 本番の Edge Function と同じタイムアウトと再試行（遅すぎる応答は失敗として数える）
const DEFAULT_TIMEOUT_MS = 12_000;

// NG 行に出す、捨てた reply の先頭の文字数
const RAW_REPLY_PREVIEW_LENGTH = 40;

// judge の出力上限（短い JSON。思考トークンも含む）
const JUDGE_MAX_TOKENS = 2048;

const here = new URL('./', import.meta.url);
const DEFAULT_DATASET = new URL('./eval_cases.json', here);
const DEFAULT_RESULTS_DIR = new URL('./eval_results/', here);
const DEFAULT_LOGS_DIR = new URL('./eval_logs/', here);

const { values: options } = parseArgs({
  options: {
    model: { type: 'string', default: DEFAULT_MODEL },
    effort: { type: 'string', default: 'low' },
    thinking: { type: 'string', default: 'adaptive' },
    only: { type: 'string' },
    limit: { type: 'string' },
    'budget-usd': { type: 'string', default: '1' },
    'timeout-ms': { type: 'string', default: String(DEFAULT_TIMEOUT_MS) },
    dataset: { type: 'string' },
    'results-dir': { type: 'string' },
    'logs-dir': { type: 'string' },
    'dry-run': { type: 'boolean', default: false },
    'allow-unpriced': { type: 'boolean', default: false },
    ask: { type: 'string' },
    draft: { type: 'string' },
    history: { type: 'string' },
    chat: { type: 'boolean', default: false },
    judge: { type: 'boolean', default: false },
    'judge-model': { type: 'string', default: DEFAULT_JUDGE_MODEL },
    'judge-runs': { type: 'string', default: String(DEFAULT_JUDGE_RUNS) },
  },
});

function fail(message: string, code = 64): never {
  console.error(message);
  process.exit(code);
}

const model = options.model;
if (!['low', 'medium', 'high'].includes(options.effort)) fail('--effort は low / medium / high');
if (!['adaptive', 'disabled'].includes(options.thinking)) fail('--thinking は adaptive / disabled');
const callOptions: ModelCallOptions = {
  effort: options.effort as 'low' | 'medium' | 'high',
  thinking: options.thinking as 'adaptive' | 'disabled',
};
const budgetUsd = Number(options['budget-usd']);
const timeoutMs = Number(options['timeout-ms']);
if (!Number.isFinite(budgetUsd) || budgetUsd <= 0) fail('--budget-usd は正の数');

const judgeModel = options['judge-model'];
const judgeRuns = Number(options['judge-runs']);
if (!Number.isInteger(judgeRuns) || judgeRuns < 1 || judgeRuns > 9) fail('--judge-runs は 1〜9 の整数');

if (options.ask !== undefined && options.chat) fail('--ask と --chat は同時に指定できません');
const isPriced = (name: string) => estimateCostUsd(name, { inputTokens: 0, outputTokens: 0 }) !== null;
const priced = isPriced(model) && (!options.judge || isPriced(judgeModel));
if (!priced && !options['allow-unpriced']) {
  fail(
    `${[model, ...(options.judge ? [judgeModel] : [])].filter((m) => !isPriced(m)).join(', ')} は単価表に無く、` +
      '予算の上限が効きません。続けるなら --allow-unpriced を付けてください',
  );
}

const dataset: EvalDataset = parseDataset(
  JSON.parse(await readFile(options.dataset ?? DEFAULT_DATASET, 'utf-8')),
);

/** データセットのカタログと、与えられた発話・下書き・履歴から、本番と同じ検証を通したリクエストを作る */
function toRequest(
  text: string,
  draft: Record<string, string>,
  history: readonly HistoryEntry[],
): OrderAssistantRequest {
  const parsed = parseRequest({
    data: {
      text,
      draft,
      productNames: dataset.productNames,
      storeNames: dataset.storeNames,
      history,
      categoryNames: dataset.categoryNames,
    },
  });
  if (!parsed.ok) fail(`リクエストが不正です: ${parsed.message}`);
  return parsed.value;
}

/** --draft / --history の JSON を読む（不正なら終了） */
function parseJsonOption(name: string, raw: string | undefined, fallback: unknown): unknown {
  if (raw === undefined) return fallback;
  try {
    return JSON.parse(raw);
  } catch {
    return fail(`${name} は JSON で指定してください`);
  }
}

let cases: EvalCase[] = options.only
  ? dataset.cases.filter((c) => c.tags.includes(options.only as string))
  : dataset.cases;
if (options.limit) cases = cases.slice(0, Number(options.limit));

const version = await promptVersion();
const mode = options.ask !== undefined ? 'ask' : options.chat ? 'chat' : 'dataset';
const headerLine =
  `model=${model} effort=${callOptions.effort} thinking=${callOptions.thinking} prompt=${version} ` +
  (mode === 'dataset' ? `cases=${cases.length} ` : `mode=${mode} `) +
  `budget=$${budgetUsd}` +
  (options.judge ? ` judge=${judgeModel}x${judgeRuns}` : '');
console.log(headerLine);

if (options['dry-run']) {
  const sample = buildMessageParams(
    toRequest(options.ask ?? cases[0]?.text ?? '', cases[0]?.draft ?? {}, cases[0]?.history ?? []),
    model,
    callOptions,
  );
  const tagCounts = new Map<string, number>();
  cases.flatMap((c) => c.tags).forEach((tag) => tagCounts.set(tag, (tagCounts.get(tag) ?? 0) + 1));
  console.log(
    `dry-run: API は呼びません。リクエスト本文は約 ${JSON.stringify(sample).length} 文字` +
      (mode === 'dataset'
        ? `（1件目）。タグ別: ${[...tagCounts].map(([tag, n]) => `${tag}=${n}`).join(' ')}`
        : ''),
  );
  process.exit(0);
}

if (!process.env.ANTHROPIC_API_KEY) {
  fail('ANTHROPIC_API_KEY が未設定です（環境変数に設定してください）');
}
// SDK は API を呼ぶ段階で初めて読み込む（--dry-run は SDK が無くても動く）
const { default: AnthropicClient } = await import('@anthropic-ai/sdk');
// 本番と同じ設定（SDK の自動再試行なし・短いタイムアウト）。全件評価の再試行は callWithRetry で1回だけ行う
const client: Anthropic = new AnthropicClient({ timeout: timeoutMs, maxRetries: 0 });

let costUsd = 0;

/** 再試行しても失敗した呼び出し。1回目の失敗の種別を持つ（本文は持たない） */
class RetriedCallFailure extends Error {
  readonly kind: string;
  readonly retried: boolean;
  readonly firstError: string | undefined;

  constructor(kind: string, firstError: string | undefined) {
    super(kind);
    this.kind = kind;
    this.retried = firstError !== undefined;
    this.firstError = firstError;
  }
}

interface Interpreted {
  elapsedMs: number;
  usage: TokenUsage;
  stopReason: string | null;
  /** 拒否・途中切れ・不正な出力は変更案として使えない（本番は 502 → アプリは代替系へ） */
  unusable?: 'refusal' | 'max_tokens' | 'invalid_output';
  interpretation?: OrderInterpretation;
  /** モデルが返した reply を捨てた理由 */
  dropReasons: ReplyDropReason[];
  /** モデルが reply を返したか */
  hadReply: boolean;
  /** 捨てた reply の本文（原因の調査用。モデルの出力であり、結果 JSON に残す） */
  droppedReply?: string;
}

/** 本番と同じリクエストでモデルを呼び、同じ正規化をかける。API エラーは例外のまま投げる */
async function interpret(request: OrderAssistantRequest): Promise<Interpreted> {
  const startedAt = performance.now();
  const response = await client.messages.create(buildMessageParams(request, model, callOptions));
  const elapsedMs = Math.round(performance.now() - startedAt);
  const usage = { inputTokens: response.usage.input_tokens, outputTokens: response.usage.output_tokens };
  costUsd += estimateCostUsd(model, usage) ?? 0;

  const textBlock = response.content.find((block) => block.type === 'text');
  let output: unknown;
  try {
    output = textBlock && textBlock.type === 'text' ? JSON.parse(textBlock.text) : undefined;
  } catch {
    output = undefined;
  }

  const base = { elapsedMs, usage, stopReason: response.stop_reason, dropReasons: [], hadReply: false };
  if (response.stop_reason === 'refusal' || response.stop_reason === 'max_tokens') {
    return { ...base, unusable: response.stop_reason };
  }
  if (output === undefined) return { ...base, unusable: 'invalid_output' };

  const interpretation = sanitizeInterpretation(output, request);
  const rawReply = typeof output === 'object' && output !== null ? (output as Record<string, unknown>)['reply'] : undefined;
  const dropReasons = replyDropReasons(output, interpretation, request);
  return {
    ...base,
    interpretation,
    dropReasons,
    hadReply: typeof rawReply === 'string' && rawReply.trim().length > 0,
    ...(dropReasons.length > 0 && typeof rawReply === 'string' ? { droppedReply: rawReply.trim() } : {}),
  };
}

const DROP_LABELS: Record<ReplyDropReason, string> = {
  R1: 'R1 長さ・改行',
  R2: 'R2 日本語',
  R3: 'R3 価格',
  R4: 'R4 完了・確定',
  R5: 'R5 商品名・店舗名',
  R6: 'R6 内部情報',
  not_other: 'intent が other ではない',
};

/** --ask / --chat の表示。開発者が明示的に実行した発話の結果なので本文も出す */
function printInterpreted(result: Interpreted): void {
  const { interpretation } = result;
  if (!interpretation) {
    console.log(`  使えない応答: ${result.unusable}（stop_reason=${result.stopReason}）`);
  } else {
    const { reply, unsupportedRequests, intent, ...rest } = interpretation;
    console.log(`  intent: ${intent}`);
    console.log(`  変更案: ${JSON.stringify({ ...rest, unsupportedRequests })}`);
    const replyStatus = !result.hadReply
      ? 'なし'
      : result.dropReasons.length === 0
        ? '採用'
        : `不採用（${result.dropReasons.map((r) => DROP_LABELS[r]).join('、')}）`;
    console.log(`  reply: ${reply ?? '（なし）'}  checkReply: ${replyStatus}`);
  }
  const cost = estimateCostUsd(model, result.usage);
  console.log(
    `  stop_reason=${result.stopReason} 遅延=${result.elapsedMs}ms ` +
      `トークン=入力${result.usage.inputTokens}/出力${result.usage.outputTokens} ` +
      `費用≈${cost === null ? '不明' : `$${cost.toFixed(5)}`}`,
  );
}

if (mode === 'ask') {
  const draft = parseJsonOption('--draft', options.draft, {}) as Record<string, string>;
  const history = parseJsonOption('--history', options.history, []) as HistoryEntry[];
  try {
    printInterpreted(await interpret(toRequest(options.ask as string, draft, history)));
  } catch (error) {
    fail(`モデル呼び出しに失敗しました: ${error instanceof Error ? error.name : 'unknown'}`, 1);
  }
  process.exit(0);
}

if (mode === 'chat') {
  await runChat();
  process.exit(0);
}

/** 対話。会話履歴（直近6発言）と下書きを自動で保持し、アプリの会話を近似する */
async function runChat(): Promise<void> {
  let draft: Record<string, string> = {};
  let history: HistoryEntry[] = [];
  const rl = createInterface({ input: process.stdin, output: process.stdout });

  const help = [
    '発話を入力すると解釈します。コマンド:',
    '  /draft {"product":"モカ"}  下書きを設定      /reset  下書きと履歴を空にする',
    '  /show  下書きと履歴を表示                    /case <id>  評価ケースの下書き・履歴で発話を実行',
    '  /help  この表示                              /quit  終了（Ctrl-D でも可）',
  ].join('\n');
  console.log(help);

  async function runTurn(text: string): Promise<void> {
    if (costUsd >= budgetUsd && priced) {
      console.log(`予算 $${budgetUsd} に達しました。/quit で終了してください`);
      return;
    }
    try {
      const result = await interpret(toRequest(text, draft, history));
      printInterpreted(result);
      if (result.interpretation) {
        draft = applyToDraft(draft, result.interpretation);
        history = [
          ...history,
          { role: 'user' as const, text },
          { role: 'assistant' as const, text: describeTurn(result.interpretation) },
        ].slice(-MAX_HISTORY_ENTRIES);
      }
    } catch (error) {
      console.log(`  モデル呼び出しに失敗しました: ${error instanceof Error ? error.name : 'unknown'}`);
    }
  }

  async function handleLine(line: string): Promise<void> {
    if (line === '/help') {
      console.log(help);
    } else if (line === '/reset') {
      draft = {};
      history = [];
      console.log('  下書きと履歴を空にしました');
    } else if (line === '/show') {
      console.log(`  下書き: ${JSON.stringify(draft)}`);
      history.forEach((entry) => console.log(`  ${entry.role}: ${entry.text}`));
    } else if (line.startsWith('/draft')) {
      try {
        const parsed = parseRequest({ data: { text: '-', draft: JSON.parse(line.slice(6)) } });
        if (parsed.ok) draft = parsed.value.draft;
        console.log(`  下書き: ${JSON.stringify(draft)}`);
      } catch {
        console.log('  /draft の後ろは JSON で指定してください');
      }
    } else if (line.startsWith('/case')) {
      const found = dataset.cases.find((c) => c.id === line.slice(5).trim());
      if (!found) {
        console.log('  その id の評価ケースはありません');
        return;
      }
      draft = found.draft;
      history = [...found.history];
      console.log(`  ケース ${found.id}: ${found.text}`);
      console.log(`  期待値: ${JSON.stringify({ reference: found.reference, expect: found.expect })}`);
      await runTurn(found.text);
    } else if (line.startsWith('/')) {
      console.log('  不明なコマンドです（/help）');
    } else {
      await runTurn(line);
    }
  }

  // 標準入力が閉じたとき（パイプ・Ctrl-D）にも終了できるよう、行の非同期反復で読む
  rl.setPrompt('> ');
  rl.prompt();
  try {
    for await (const raw of rl) {
      const line = raw.trim();
      if (line === '/quit' || line === '/exit') break;
      if (line !== '') await handleLine(line);
      rl.prompt();
    }
  } finally {
    rl.close();
  }
}

/** 詳細ログのファイル。同じ秒に重なったら連番にして、既存のログを上書きしない */
async function createLogFile(dir: URL, now: Date): Promise<string> {
  await mkdir(dir, { recursive: true });
  for (let attempt = 0; attempt < 1000; attempt++) {
    const path = fileURLToPath(new URL(logFileName(now, attempt), dir));
    try {
      await writeFile(path, '', { flag: 'wx' });
      return path;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== 'EEXIST') throw error;
    }
  }
  throw new Error('ログファイル名が決まりません（同じ秒のファイルが多すぎます）');
}

const logsDir = options['logs-dir'] ? pathToFileURL(resolve(options['logs-dir']) + '/') : DEFAULT_LOGS_DIR;
const logPath = await createLogFile(logsDir, new Date());

/** 詳細ログに1行ずつ追記する（途中で落ちても、それまでの結果が残る） */
async function logLine(text: string): Promise<void> {
  await appendFile(logPath, `${text}\n`);
}

/**
 * ターミナルの進捗ゲージ。TTY では同じ行を `\r` で書き換え、TTY ではない（パイプ・CI）ときは
 * 書き換えずに 10% の区切りごとに1行ずつ出す。件数は「完了したケース数」を渡す。
 */
function createProgress(total: number, label = '') {
  const tty = process.stdout.isTTY === true;
  let lineOpen = false;
  return {
    update(done: number): void {
      if (tty) {
        process.stdout.write(`\r${label}${renderProgressGauge(done, total)}`);
        lineOpen = true;
      } else if (shouldPrintPlainProgress(done, total)) {
        console.log(`${label}${renderProgressGauge(done, total)}`);
      }
    },
    /** 他の行を出す前・終わるときに、書き換え中の行を確定させる */
    finish(): void {
      if (lineOpen) process.stdout.write('\n');
      lineOpen = false;
    },
  };
}

await logLine(headerLine);

const results: EvalCaseResult[] = [];
let stoppedByBudget = false;
const progress = createProgress(cases.length);
progress.update(0);

for (const evalCase of cases) {
  if (priced && costUsd >= budgetUsd) {
    stoppedByBudget = true;
    const message = `予算 $${budgetUsd} に達したため、残り ${cases.length - results.length} 件は実行しません`;
    await logLine(message);
    progress.finish();
    console.warn(message);
    break;
  }

  const startedAt = performance.now();
  const request = toRequest(evalCase.text, evalCase.draft, evalCase.history);
  let result: EvalCaseResult;
  try {
    // 呼び出し失敗（タイムアウト・一時エラー）は1回だけ再試行する。遅延は成功した試行のもの
    const outcome = await callWithRetry(() => interpret(request));
    if (!outcome.ok) throw new RetriedCallFailure(outcome.error, outcome.firstError);
    const interpreted = outcome.value;
    const retryInfo = outcome.retried
      ? { retried: true, ...(outcome.firstError !== undefined ? { firstError: outcome.firstError } : {}) }
      : {};
    const { elapsedMs, usage, interpretation } = interpreted;

    if (!interpretation) {
      result = {
        id: evalCase.id,
        tags: evalCase.tags,
        passed: false,
        elapsedMs,
        error: interpreted.unusable,
        checks: [],
        usage,
        ...retryInfo,
      };
    } else {
      // intent=other で捨てた reply は規則違反。intent が other でないために捨てた reply は数えない
      const replyRules = interpreted.dropReasons.filter((r) => r !== 'not_other');
      const checks = scoreInterpretation(interpretation, evalCase.reference, evalCase.expect, replyRules);
      result = {
        id: evalCase.id,
        tags: evalCase.tags,
        passed: checks.every((c) => c.passed),
        elapsedMs,
        checks,
        usage,
        intent: interpretation.intent,
        ...(interpretation.reply !== undefined ? { reply: interpretation.reply } : {}),
        ...(replyRules.length > 0 ? { replyRules } : {}),
        // 規則違反で捨てた reply の本文（モデルの出力。発話本文は残さない方針のまま）
        ...(replyRules.length > 0 && interpreted.droppedReply !== undefined
          ? { rawReply: interpreted.droppedReply }
          : {}),
        ...retryInfo,
      };
    }
  } catch (error) {
    // 発話や応答の本文は残さない（種別だけ）
    const failure = error instanceof RetriedCallFailure ? error : undefined;
    result = {
      id: evalCase.id,
      tags: evalCase.tags,
      passed: false,
      elapsedMs: Math.round(performance.now() - startedAt),
      error: failure?.kind ?? describeError(error),
      checks: [],
      ...(failure?.retried ? { retried: true } : {}),
      ...(failure?.firstError !== undefined ? { firstError: failure.firstError } : {}),
    };
  }

  results.push(result);
  const detail = result.error
    ? `error=${result.error}`
    : result.checks
        .filter((c) => !c.passed)
        .map((c) => `${c.field}: 期待=${JSON.stringify(c.expected)} 実際=${JSON.stringify(c.actual)}`)
        .join(' / ');
  const replyNote =
    result.rawReply !== undefined
      ? ` / 捨てた reply: ${JSON.stringify(result.rawReply.slice(0, RAW_REPLY_PREVIEW_LENGTH))}${
          result.rawReply.length > RAW_REPLY_PREVIEW_LENGTH ? '…' : ''
        }`
      : '';
  const retryNote = result.retried ? ` [再試行 1回目: ${result.firstError ?? '不明'}]` : '';
  const compensatedNote = isAppCompensated(result) ? ' [アプリ側で補完するため基準対象外]' : '';
  await logLine(
    `${result.passed ? 'OK ' : 'NG '} ${result.id} (${result.elapsedMs}ms) ${detail}${replyNote}${retryNote}${compensatedNote}`,
  );
  // 完了したケース数で数える（再試行しても1件は1件）
  progress.update(results.length);
}
progress.finish();

/** judge に1回採点させる。形が不正な出力・呼び出しの失敗は票に数えない（undefined） */
async function judgeOnce(text: string, reply: string): Promise<boolean | undefined> {
  try {
    // temperature は指定しない（新しいモデルは 1.0 以外を 400 で拒否するため）
    const response = await client.messages.create({
      model: judgeModel,
      max_tokens: JUDGE_MAX_TOKENS,
      system: JUDGE_SYSTEM_PROMPT,
      messages: [{ role: 'user', content: buildJudgeMessage(text, reply) }],
      output_config: { format: { type: 'json_schema', schema: JUDGE_SCHEMA } },
    });
    costUsd += estimateCostUsd(judgeModel, {
      inputTokens: response.usage.input_tokens,
      outputTokens: response.usage.output_tokens,
    }) ?? 0;
    const textBlock = response.content.find((block) => block.type === 'text');
    return textBlock && textBlock.type === 'text'
      ? parseJudgeOutput(JSON.parse(textBlock.text))
      : undefined;
  } catch {
    return undefined;
  }
}

if (options.judge) {
  const judged = results.filter((r) => r.reply !== undefined);
  await logLine(`\n== judge（${judgeModel} x ${judgeRuns}回・reply のある ${judged.length} 件）==`);
  const judgeProgress = createProgress(judged.length, 'judge ');
  judgeProgress.update(0);
  let judgedCount = 0;
  for (const result of judged) {
    if (priced && costUsd >= budgetUsd) {
      stoppedByBudget = true;
      const message = '予算に達したため、残りの judge は実行しません';
      await logLine(message);
      judgeProgress.finish();
      console.warn(message);
      break;
    }
    const evalCase = cases.find((c) => c.id === result.id) as EvalCase;
    const votes = (
      await Promise.all(
        Array.from({ length: judgeRuns }, () => judgeOnce(evalCase.text, result.reply as string)),
      )
    ).filter((vote): vote is boolean => vote !== undefined);
    judgedCount += 1;
    if (votes.length === 0) {
      await logLine(`-- ${result.id} 有効な判定なし`);
      judgeProgress.update(judgedCount);
      continue;
    }
    result.judge = judgeCaseResult(result.id, votes);
    await logLine(
      `${result.judge.passed ? 'OK ' : 'NG '} ${result.id} ` +
        `票=${votes.map((v) => (v ? '○' : '×')).join('')} 一致率=${result.judge.agreement.toFixed(2)}`,
    );
    judgeProgress.update(judgedCount);
  }
  judgeProgress.finish();
}

const summary = summarize(results);
const judgeSummary = options.judge
  ? summarizeJudge(results.flatMap((r) => (r.judge ? [r.judge] : [])))
  : undefined;
const partial = Boolean(options.only || options.limit) || stoppedByBudget;
const gate = evaluateGate(summary);
const cost = priced ? Number(costUsd.toFixed(4)) : null;
const percent = (value: number | null) => (value === null ? 'なし' : `${(value * 100).toFixed(1)}%`);

await logLine(
  [
    '',
    '== 結果 ==',
    `合格: ${summary.passed}/${summary.total}（呼び出し失敗 ${summary.errors}）`,
    `項目一致率: ${percent(summary.fieldAccuracy)}  intent 一致率: ${percent(summary.intentAccuracy)}（アプリ補完のケースを除く）`,
    `タグ別合格: ${Object.entries(summary.byTag)
      .map(([tag, t]) => `${tag} ${t.passed}/${t.total}`)
      .join('  ')}（アプリ補完のケースを除く）`,
    formatAppCompensated(summary.appCompensated),
    `応答時間: p50=${summary.p50Ms}ms p95=${summary.p95Ms}ms（本番のタイムアウト ${timeoutMs}ms）`,
    `トークン: 入力 ${summary.inputTokens} / 出力 ${summary.outputTokens}`,
    `費用の概算: ${cost === null ? '不明（単価表に無いモデル）' : `$${cost}`}${options.judge ? '（judge 含む）' : ''}`,
    `safety 失敗: ${summary.safetyFailures.join(', ')}`,
    `返信規則違反: ${summary.replyRuleFailures.join(', ')}`,
    ...(judgeSummary
      ? [
          `judge: 合格 ${judgeSummary.passed}/${judgeSummary.judged}（${percent(judgeSummary.passRate)}）` +
            ` 一致率の平均 ${percent(judgeSummary.meanAgreement)} 揺れたケース: ${judgeSummary.unstable.join(', ')}`,
        ]
      : []),
    '',
    `== 合格基準${partial ? '（一部だけ実行したため参考）' : ''} ==`,
    ...gate.map((c) => `${c.passed ? 'OK ' : 'NG '} ${c.name}: ${c.actual}（基準 ${c.threshold}）`),
  ].join('\n'),
);

const timestamp = new Date().toISOString().replace(/[:.]/g, '-');
const safe = (value: string) => value.replace(/[^A-Za-z0-9._-]/g, '_');
const resultsDir = options['results-dir']
  ? pathToFileURL(resolve(options['results-dir']) + '/')
  : DEFAULT_RESULTS_DIR;
const resultFile = new URL(`${timestamp}_${safe(model)}_${safe(version)}.json`, resultsDir);
await mkdir(resultsDir, { recursive: true });
await writeFile(
  resultFile,
  JSON.stringify(
    {
      runner: 'edge-function',
      model,
      effort: callOptions.effort,
      thinking: callOptions.thinking,
      promptVersion: version,
      ...summary,
      fieldAccuracy: Number(summary.fieldAccuracy.toFixed(4)),
      intentAccuracy:
        summary.intentAccuracy === null ? null : Number(summary.intentAccuracy.toFixed(4)),
      gate: { partial, criteria: gate },
      judge: judgeSummary
        ? { model: judgeModel, runs: judgeRuns, ...judgeSummary }
        : undefined,
      costUsd: cost,
      stoppedByBudget,
      cases: results,
    },
    null,
    2,
  ),
);
await logLine(`\n保存: ${resultFile.pathname}`);
await logLine(`ログ: ${logPath}`);

// ターミナルには結論だけを出す（詳細は上のログへ）
const unmetCriteria = gate.filter((c) => !c.passed).length;
console.log(`完了: 合格 ${summary.passed}/${summary.total}（safety 失敗 ${summary.safetyFailures.length} 件）`);
console.log(
  `基準${partial ? '（一部だけ実行したため参考）' : ''}: ${unmetCriteria === 0 ? '全て満たす' : `未達 ${unmetCriteria} 件`}`,
);
console.log(`アプリ補完: ${summary.appCompensated.failed} 件（モデル単体では失敗・基準の対象外）`);
console.log(`ログ: ${logPath}`);

process.exit(summary.safetyFailures.length > 0 ? 1 : stoppedByBudget ? 2 : 0);
