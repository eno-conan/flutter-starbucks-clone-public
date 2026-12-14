import 'dart:convert';

/// テスト失敗の分類。
///
/// 自動修復ループが「コードを直す」「環境を直す」「再実行するだけ」の
/// どれを選ぶべきかを判断するための軸。この分類を持たないループは、
/// ネットワーク起因の失敗をコード修正で直そうとしてテストを壊す。
enum FailureClass {
  /// expect の不一致。
  assertion('assertion', 'アサーション不一致', '期待値と実装のどちらが正しいかを判断して修正する'),

  /// 待機条件が時間内に満たされなかった。
  timeout('timeout', 'タイムアウト', '待機条件を見直す（待ち時間を伸ばすだけの修正は禁止）'),

  /// 設定ファイル欠落・初期化失敗・コンパイル失敗など。
  env('env', '環境・初期化', 'テスト環境を直す。テストコードは触らない'),

  /// ネットワーク／バックエンド起因。
  infra('infra', 'ネットワーク・バックエンド', '1回だけ再実行する。コードは触らない'),

  /// 未捕捉の例外・クラッシュ。
  crash('crash', '例外・クラッシュ', '最優先で修正する');

  const FailureClass(this.id, this.label, this.action);

  /// ログ・grep 用の安定した識別子。
  final String id;

  /// 人間向けラベル。
  final String label;

  /// このクラスの失敗に対して取るべき行動。
  final String action;
}

/// 失敗した 1 件のテスト。
class TestFailureRecord {
  const TestFailureRecord({
    required this.name,
    required this.failureClass,
    required this.error,
    this.location,
    this.expected,
    this.actual,
    this.which,
    this.stackFrames = const <String>[],
    this.prints = const <String>[],
  });

  /// グループ名を含むテスト名。
  final String name;

  /// 失敗の分類。
  final FailureClass failureClass;

  /// エラーメッセージ全文（描画時に切り詰める）。
  final String error;

  /// `path/to/file.dart:12` 形式のテスト定義位置。
  final String? location;

  /// matcher の `Expected:` 行。
  final String? expected;

  /// matcher の `Actual:` 行。
  final String? actual;

  /// matcher の `Which:` 行。
  final String? which;

  /// リポジトリ内のフレームを優先した、スタックトレースの先頭数行。
  final List<String> stackFrames;

  /// このテストが失敗前に出力した内容（末尾のみ）。
  final List<String> prints;
}

/// 1 回のテスト実行の集計結果。
class TestRunDigest {
  const TestRunDigest({
    required this.passed,
    required this.skipped,
    required this.failures,
  });

  /// 成功したテスト数（スキップを除く）。
  final int passed;

  /// スキップされたテスト数。
  final int skipped;

  /// 失敗したテスト。
  final List<TestFailureRecord> failures;

  /// 実行されたテストの総数。
  int get total => passed + skipped + failures.length;

  /// 失敗数。
  int get failed => failures.length;

  /// 失敗が 0 件かどうか。
  bool get isSuccess => failures.isEmpty;

  /// 分類ごとの失敗件数。
  Map<FailureClass, int> get failureCounts {
    final Map<FailureClass, int> counts = <FailureClass, int>{};
    for (final TestFailureRecord failure in failures) {
      counts[failure.failureClass] = (counts[failure.failureClass] ?? 0) + 1;
    }
    return counts;
  }
}

/// `flutter test --file-reporter=json:<path>` が出力する JSON レポートを解析する。
///
/// レポートは 1 行 1 JSON オブジェクトの形式。解釈できない行は無視する
/// （レポートに他の出力が混ざっても解析全体を落とさないため）。
///
/// [rootDir] を渡すと、絶対パスをリポジトリ相対パスに正規化する。
TestRunDigest buildDigest(String reportContents, {String? rootDir}) {
  final Map<int, _TestMeta> tests = <int, _TestMeta>{};
  final Map<int, List<_ErrorEvent>> errorsByTest = <int, List<_ErrorEvent>>{};
  final Map<int, List<String>> printsByTest = <int, List<String>>{};
  final List<TestFailureRecord> failures = <TestFailureRecord>[];
  var passed = 0;
  var skipped = 0;

  for (final String line in const LineSplitter().convert(reportContents)) {
    final Map<String, Object?>? event = _decodeEvent(line);
    if (event == null) {
      continue;
    }
    final String? type = _string(event, 'type');

    if (type == 'testStart') {
      final Map<String, Object?>? test = _map(event, 'test');
      final int? id = test == null ? null : _int(test, 'id');
      if (test == null || id == null) {
        continue;
      }
      // root_url / root_line は、テストがヘルパー経由で定義された場合に
      // 「元のテストファイル上の位置」を指す。あればそちらを優先する。
      final String? rootUrl = _string(test, 'root_url');
      tests[id] = _TestMeta(
        name: _string(test, 'name') ?? '(名前不明のテスト)',
        url: rootUrl ?? _string(test, 'url'),
        line: rootUrl != null ? _int(test, 'root_line') : _int(test, 'line'),
      );
    } else if (type == 'print') {
      final int? id = _int(event, 'testID');
      final String? message = _string(event, 'message');
      if (id == null || message == null) {
        continue;
      }
      printsByTest.putIfAbsent(id, () => <String>[]).add(message);
    } else if (type == 'error') {
      final int? id = _int(event, 'testID');
      if (id == null) {
        continue;
      }
      errorsByTest.putIfAbsent(id, () => <_ErrorEvent>[]).add(
        _ErrorEvent(
          error: _string(event, 'error') ?? '',
          stackTrace: _string(event, 'stackTrace') ?? '',
          isFailure: _bool(event, 'isFailure'),
        ),
      );
    } else if (type == 'testDone') {
      final int? id = _int(event, 'testID');
      if (id == null) {
        continue;
      }
      final bool succeeded = _string(event, 'result') == 'success';
      final bool wasSkipped = _bool(event, 'skipped');
      // hidden なテストは package:test が内部生成した仮想テスト
      // （スイートのロード、setUpAll など）。成功時は数えないが、
      // 失敗時は「環境・初期化の失敗」そのものなので必ず拾う。
      final bool hidden = _bool(event, 'hidden');

      if (succeeded) {
        if (hidden) {
          continue;
        }
        if (wasSkipped) {
          skipped += 1;
        } else {
          passed += 1;
        }
        continue;
      }

      failures.add(
        _buildFailure(
          meta: tests[id],
          errors: errorsByTest[id] ?? const <_ErrorEvent>[],
          prints: printsByTest[id] ?? const <String>[],
          rootDir: rootDir,
        ),
      );
    }
  }

  return TestRunDigest(passed: passed, skipped: skipped, failures: failures);
}

TestFailureRecord _buildFailure({
  required _TestMeta? meta,
  required List<_ErrorEvent> errors,
  required List<String> prints,
  required String? rootDir,
}) {
  final _ErrorEvent event = errors.isEmpty
      ? const _ErrorEvent(error: '（エラー詳細がレポートに含まれていません）', stackTrace: '', isFailure: false)
      : errors.first;

  final String errorText = _resolveErrorText(event.error, prints);
  // 例外ブロックを本文へ昇格させた場合、print 側は本文と重複するので出さない。
  final List<String> otherPrints = errorText == event.error ? prints : const <String>[];

  return TestFailureRecord(
    name: meta?.name ?? '(名前不明のテスト)',
    failureClass: classifyFailure(error: errorText, isFailure: event.isFailure),
    error: errorText,
    location: _describeLocation(meta, rootDir),
    expected: _matcherLine(errorText, 'Expected'),
    actual: _matcherLine(errorText, 'Actual'),
    which: _matcherLine(errorText, 'Which'),
    stackFrames: _topFrames(event.stackTrace, rootDir),
    prints: otherPrints.length <= _maxPrints
        ? otherPrints
        : otherPrints.sublist(otherPrints.length - _maxPrints),
  );
}

/// 統合テストで error が定型文しか持たない場合に、実体を print から拾う。
///
/// `flutter test integration_test/` は LiveTestWidgetsFlutterBinding で動くため、
/// expect の失敗は FlutterError 経由で出力され、レポートの error には
/// [_liveBindingPlaceholder] しか載らない。Expected / Actual や
/// `expectVisible` が添えた画面状態はすべて print 側に流れる。
///
/// これを拾わないと、統合テストの失敗は常に「何が NG か分からない」ままになる
/// （Issue #934 の出発点そのものが統合テストで再発する）。
String _resolveErrorText(String error, List<String> prints) {
  if (!error.contains(_liveBindingPlaceholder)) {
    return error;
  }
  // 例外ブロックが 1 つの print に収まるとは限らない。行単位で分割されて
  // 届くことがあり、その場合ヘッダー行だけの print を拾っても中身が取れない。
  // 最後のヘッダー以降をすべて連結して 1 つの本文として扱う。
  final int start = prints.lastIndexWhere(
    (String message) => message.contains(_flutterExceptionHeader),
  );
  if (start < 0) {
    return error;
  }
  return prints.sublist(start).join('\n');
}

/// エラーメッセージから失敗の分類を決める。
///
/// 判定順序には意味がある。
/// 1. 環境・初期化の失敗は、テスト本体に到達する前に起きるので最優先で切り分ける
/// 2. ネットワーク起因は「コードを触ってはいけない」ため、アサーションより先に判定する
/// 3. `waitUntil` が付与する明示マーカーは、TestFailure であっても timeout として扱う
/// 4. 上記に当たらない TestFailure はアサーション不一致
/// 5. Flutter 自身が投げるタイムアウト（TestFailure ではない）
/// 6. 残りはクラッシュ
FailureClass classifyFailure({required String error, required bool isFailure}) {
  if (_matchesAny(error, _envPatterns)) {
    return FailureClass.env;
  }
  if (_matchesAny(error, _infraPatterns)) {
    return FailureClass.infra;
  }
  if (error.contains(waitUntilTimeoutMarker)) {
    return FailureClass.timeout;
  }
  // isFailure は package:test が付ける印。統合テストでは FlutterError 経由に
  // なるため false のまま来るので、例外ブロックの文言でも判定する。
  if (isFailure || error.contains('TestFailure was thrown')) {
    return FailureClass.assertion;
  }
  if (_matchesAny(error, _timeoutPatterns)) {
    return FailureClass.timeout;
  }
  return FailureClass.crash;
}

/// `waitUntil` ヘルパーがタイムアウト時に必ず含める識別子。
///
/// `test/helpers/ui_expect.dart` と対になっている。分類を
/// 曖昧なメッセージ照合ではなく明示マーカーで行うためのもの。
const String waitUntilTimeoutMarker = '[waitUntil:timeout]';

/// ダイジェストを Markdown として描画する。
///
/// 先頭に 1 行の機械可読サマリを置く。自動修復ループやログ検索が
/// 全文を読まずに状況を判断できるようにするため。
String renderDigest(TestRunDigest digest, {int maxFailures = 20}) {
  final StringBuffer out = StringBuffer();
  final String classSummary = digest.failureCounts.entries
      .map((MapEntry<FailureClass, int> e) => '${e.key.id}:${e.value}')
      .join(',');

  out.writeln(
    'DIGEST_SUMMARY total=${digest.total} passed=${digest.passed} '
    'failed=${digest.failed} skipped=${digest.skipped} '
    'classes=${classSummary.isEmpty ? '-' : classSummary}',
  );
  out.writeln();

  if (digest.isSuccess) {
    out.writeln('✅ 失敗はありません（${digest.passed} 件成功 / ${digest.skipped} 件スキップ）。');
    return out.toString();
  }

  out.writeln('## ❌ 失敗 ${digest.failed} 件');
  out.writeln();

  final List<TestFailureRecord> shown = digest.failures.length <= maxFailures
      ? digest.failures
      : digest.failures.sublist(0, maxFailures);

  for (var i = 0; i < shown.length; i++) {
    _writeFailure(out, i + 1, shown[i]);
  }

  if (digest.failures.length > shown.length) {
    out.writeln('（他 ${digest.failures.length - shown.length} 件は省略）');
  }

  return out.toString();
}

void _writeFailure(StringBuffer out, int index, TestFailureRecord failure) {
  out.writeln('### $index. [${failure.failureClass.id}] ${failure.name}');
  out.writeln();
  out.writeln('- 分類: ${failure.failureClass.label}');
  out.writeln('- 対処: ${failure.failureClass.action}');
  if (failure.location != null) {
    out.writeln('- 位置: `${failure.location}`');
  }
  if (failure.expected != null) {
    out.writeln('- Expected: `${failure.expected}`');
  }
  if (failure.actual != null) {
    out.writeln('- Actual: `${failure.actual}`');
  }
  if (failure.which != null) {
    out.writeln('- Which: `${failure.which}`');
  }
  out.writeln();
  out.writeln('```');
  out.writeln(_truncate(failure.error, _maxErrorChars));
  out.writeln('```');

  if (failure.stackFrames.isNotEmpty) {
    out.writeln();
    out.writeln('スタック:');
    out.writeln('```');
    failure.stackFrames.forEach(out.writeln);
    out.writeln('```');
  }

  if (failure.prints.isNotEmpty) {
    out.writeln();
    out.writeln('失敗前の出力:');
    out.writeln('```');
    for (final String message in failure.prints) {
      out.writeln(_truncate(message, _maxPrintChars));
    }
    out.writeln('```');
  }

  out.writeln();
}

// --- 解析ヘルパー -----------------------------------------------------------

const int _maxPrints = 5;

/// 本文の上限。統合テストの例外ブロックは Expected / Actual に続いて
/// `expectVisible` が添えた画面状態が入るため、1200 字では足りない。
const int _maxErrorChars = 2500;
const int _maxPrintChars = 300;

/// 統合テストで error に載る定型文。実体は print 側にある。
const String _liveBindingPlaceholder = 'Test failed. See exception logs above.';

/// Flutter が例外を出力するときのヘッダ。
const String _flutterExceptionHeader = 'EXCEPTION CAUGHT BY';
const int _maxStackFrames = 3;

/// リポジトリ由来のフレームを見分けるパターン。
final RegExp _ownFramePattern = RegExp(r'package:testingapp/|integration_test/|(^|/)test/');

final List<RegExp> _envPatterns = <RegExp>[
  RegExp('Failed to load'),
  RegExp('Compilation failed'),
  RegExp("Couldn't resolve the package"),
  RegExp(r'test_config\.dart'),
  RegExp('MissingPluginException'),
  RegExp('NotInitializedError'),
  RegExp(r'You must initialize the .{0,40}instance', caseSensitive: false),
  RegExp(r'\[core/no-app\]'),
  RegExp('dotenv', caseSensitive: false),
];

final List<RegExp> _infraPatterns = <RegExp>[
  RegExp('SocketException'),
  RegExp('HandshakeException'),
  RegExp('ClientException'),
  RegExp('HttpException'),
  RegExp('Failed host lookup'),
  RegExp('Network is unreachable'),
  RegExp('AuthRetryableFetchException'),
  RegExp('Connection (refused|closed|reset|timed out)', caseSensitive: false),
  RegExp(r'statusCode: 5\d\d'),
  RegExp(r'\b5(00|02|03|04)\b .{0,30}(Gateway|Unavailable|Server Error)', caseSensitive: false),
];

final List<RegExp> _timeoutPatterns = <RegExp>[
  RegExp('pumpAndSettle timed out'),
  RegExp('TimeoutException'),
  RegExp('timed out after'),
];

bool _matchesAny(String input, List<RegExp> patterns) {
  for (final RegExp pattern in patterns) {
    if (pattern.hasMatch(input)) {
      return true;
    }
  }
  return false;
}

Map<String, Object?>? _decodeEvent(String line) {
  final String trimmed = line.trim();
  if (!trimmed.startsWith('{')) {
    return null;
  }
  try {
    final Object? decoded = jsonDecode(trimmed);
    return decoded is Map<String, Object?> ? decoded : null;
  } on FormatException {
    return null;
  }
}

String? _string(Map<String, Object?> map, String key) {
  final Object? value = map[key];
  return value is String ? value : null;
}

int? _int(Map<String, Object?> map, String key) {
  final Object? value = map[key];
  return value is int ? value : null;
}

bool _bool(Map<String, Object?> map, String key) {
  final Object? value = map[key];
  return value is bool && value;
}

Map<String, Object?>? _map(Map<String, Object?> map, String key) {
  final Object? value = map[key];
  return value is Map<String, Object?> ? value : null;
}

/// matcher が出力する `Expected: ...` のような行を 1 行だけ抜き出す。
String? _matcherLine(String error, String label) {
  for (final String line in const LineSplitter().convert(error)) {
    final String trimmed = line.trim();
    if (trimmed.startsWith('$label:')) {
      return trimmed.substring(label.length + 1).trim();
    }
  }
  return null;
}

/// スタックトレースの先頭数フレームを返す。
///
/// リポジトリ由来のフレームがあればそれを優先する。フレームワーク内部の
/// フレームだけを見せても修正箇所の手がかりにならないため。
List<String> _topFrames(String stackTrace, String? rootDir) {
  // 判定より先に正規化する。Windows のフレームは `test\tool\foo.dart` の形で
  // 来るため、区切り文字を揃える前に照合するとリポジトリ由来だと分からない。
  final List<String> lines = const LineSplitter()
      .convert(stackTrace)
      .map((String line) => _relativePath(line.trim(), rootDir))
      .where((String line) => line.isNotEmpty)
      .toList();

  final List<String> own =
      lines.where((String line) => _ownFramePattern.hasMatch(line)).toList();
  final List<String> selected = own.isNotEmpty ? own : lines;

  return selected.take(_maxStackFrames).toList();
}

String? _describeLocation(_TestMeta? meta, String? rootDir) {
  final String? url = meta?.url;
  if (url == null) {
    return null;
  }
  final String path = _relativePath(url, rootDir);
  final int? line = meta?.line;
  return line == null ? path : '$path:$line';
}

/// `file://` URI と絶対パスをリポジトリ相対の表記に直す。
///
/// 出力は常にスラッシュ区切りに揃える。レポートには
/// `file:///C:/...`（URI）と `test\tool\foo.dart`（Windows のスタック）が
/// 混在するため、表記を揃えないと相対化もフレーム判定も効かない。
String _relativePath(String input, String? rootDir) {
  var result = _toSlashSeparated(input);
  result = result.replaceAllMapped(
    RegExp(r'file://\S*'),
    (Match match) => _fileUriToPath(match.group(0) ?? ''),
  );

  if (rootDir == null || rootDir.isEmpty) {
    return result;
  }
  final String root = _toSlashSeparated(rootDir);
  final String prefix = root.endsWith('/') ? root : '$root/';
  return _removeAllIgnoreCase(result, prefix);
}

/// [input] から [pattern] をすべて取り除く（大小同一視）。
///
/// Windows はドライブレターの大小が揺れる（`C:/` と `c:/`）ため、
/// 完全一致だと相対化に失敗する。大小同一視で長さが変わる文字が
/// 含まれる場合は位置がずれるので、そのときは完全一致に退避する。
String _removeAllIgnoreCase(String input, String pattern) {
  final String lowerInput = input.toLowerCase();
  final String lowerPattern = pattern.toLowerCase();
  if (lowerInput.length != input.length || lowerPattern.length != pattern.length) {
    return input.replaceAll(pattern, '');
  }

  final StringBuffer buffer = StringBuffer();
  var index = 0;
  while (index <= input.length) {
    final int found = lowerInput.indexOf(lowerPattern, index);
    if (found < 0) {
      buffer.write(input.substring(index));
      break;
    }
    buffer.write(input.substring(index, found));
    index = found + pattern.length;
  }
  return buffer.toString();
}

// r'\' は raw string がバックスラッシュで終われないため書けない。
// RegExp の raw string ならエスケープを避けられる。
String _toSlashSeparated(String input) => input.replaceAll(RegExp(r'\\'), '/');

/// `file://` URI をパス表記に直す。
///
/// `Uri.toFilePath()` は実行 OS の区切り文字を使う（Windows では `\`）ため
/// 使わない。`Uri.path` ならスラッシュ区切りかつパーセントデコード済みで得られる。
String _fileUriToPath(String uriText) {
  try {
    final String path = Uri.parse(uriText).path;
    // Windows の `/C:/Users/...` は先頭のスラッシュを落とす。
    return RegExp(r'^/[A-Za-z]:/').hasMatch(path) ? path.substring(1) : path;
  } on FormatException {
    return uriText;
  }
}

String _truncate(String input, int maxChars) {
  if (input.length <= maxChars) {
    return input;
  }
  return '${input.substring(0, maxChars)}\n…（${input.length - maxChars} 文字省略）';
}

class _TestMeta {
  const _TestMeta({required this.name, required this.url, required this.line});

  final String name;
  final String? url;
  final int? line;
}

class _ErrorEvent {
  const _ErrorEvent({
    required this.error,
    required this.stackTrace,
    required this.isFailure,
  });

  final String error;
  final String stackTrace;

  /// `true` なら expect 由来の TestFailure、`false` なら投げられた例外。
  final bool isFailure;
}
