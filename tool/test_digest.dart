import 'dart:io';

import 'src/test_report_digest.dart';

/// `flutter test --file-reporter=json:<path>` のレポートを、失敗の要点だけに
/// 圧縮したダイジェストへ変換する CLI。
///
/// ```bash
/// dart run tool/test_digest.dart build/reports/test.json --out build/reports/digest.md
/// ```
///
/// 生ログではなくこのダイジェストを読むことで、失敗の内容と分類を
/// 短い出力から判断できる。`scripts/run-tests.sh` から自動で呼ばれる。
void main(List<String> args) {
  String? reportPath;
  String? outPath;

  for (var i = 0; i < args.length; i++) {
    final String arg = args[i];
    if (arg == '--out' && i + 1 < args.length) {
      outPath = args[i + 1];
      i += 1;
    } else if (arg.startsWith('--out=')) {
      outPath = arg.substring('--out='.length);
    } else if (arg == '-h' || arg == '--help') {
      stdout.writeln(_usage);
      return;
    } else if (!arg.startsWith('-')) {
      reportPath ??= arg;
    }
  }

  if (reportPath == null) {
    stderr.writeln('レポートのパスが指定されていません。\n\n$_usage');
    exitCode = 2;
    return;
  }

  final File report = File(reportPath);
  if (!report.existsSync()) {
    stderr.writeln(
      'レポートが見つかりません: $reportPath\n'
      'flutter test が起動前に失敗した可能性があります（コンパイルエラーなど）。',
    );
    exitCode = 2;
    return;
  }

  final TestRunDigest digest = buildDigest(
    report.readAsStringSync(),
    rootDir: Directory.current.path,
  );
  final String rendered = renderDigest(digest);

  stdout.write(rendered);

  if (outPath != null) {
    final File outFile = File(outPath);
    outFile.parent.createSync(recursive: true);
    outFile.writeAsStringSync(rendered);
    stdout.writeln('ダイジェストを書き出しました: $outPath');
  }
}

const String _usage = '''
使い方: dart run tool/test_digest.dart <report.json> [--out <digest.md>]

  <report.json>  flutter test --file-reporter=json:<path> が出力したファイル
  --out <path>   ダイジェストをファイルにも書き出す（CI の artifact 用）
''';
