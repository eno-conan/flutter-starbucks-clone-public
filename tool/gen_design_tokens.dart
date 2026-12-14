import 'dart:io';

import 'src/design_tokens_generator.dart';

/// `design/tokens.json` から `lib/constants/design_tokens.g.dart` を生成する CLI。
///
/// ```bash
/// dart run tool/gen_design_tokens.dart          # 生成して書き込む
/// dart run tool/gen_design_tokens.dart --check  # 書き込まず、生成物が最新かだけ確認する（CI 用）
/// ```
///
/// `--check` は、ファイルが古いとき終了コード 1 で終わる。
/// 生成物は手編集せず、トークンを変えるときは JSON を直して再生成し、同じ PR に含める。
const String _tokensPath = 'design/tokens.json';
const String _outputPath = 'lib/constants/design_tokens.g.dart';

void main(List<String> args) {
  final bool check = args.contains('--check');

  final File tokens = File(_tokensPath);
  if (!tokens.existsSync()) {
    stderr.writeln('$_tokensPath が見つかりません。リポジトリのルートで実行してください。');
    exitCode = 2;
    return;
  }

  final String generated = generateDesignTokens(tokens.readAsStringSync());
  final File output = File(_outputPath);

  if (check) {
    final bool upToDate = output.existsSync() && output.readAsStringSync() == generated;
    if (!upToDate) {
      stderr.writeln(
        '$_outputPath が $_tokensPath と一致しません。'
        '`dart run tool/gen_design_tokens.dart` を実行してください。',
      );
      exitCode = 1;
    }
    return;
  }

  output.parent.createSync(recursive: true);
  output.writeAsStringSync(generated);
  stdout.writeln('$_outputPath を生成しました。');
}
