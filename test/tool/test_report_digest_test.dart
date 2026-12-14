import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/test_report_digest.dart';

/// `flutter test --file-reporter=json:` のレポート 1 行分を組み立てる。
String _line(Map<String, Object?> event) => jsonEncode(event);

String _report(List<Map<String, Object?>> events) => events.map(_line).join('\n');

Map<String, Object?> _testStart({
  required int id,
  required String name,
  String? url,
  int? line,
  String? rootUrl,
  int? rootLine,
}) {
  return <String, Object?>{
    'type': 'testStart',
    'test': <String, Object?>{
      'id': id,
      'name': name,
      'suiteID': 0,
      'groupIDs': <int>[],
      'url': url,
      'line': line,
      'root_url': ?rootUrl,
      'root_line': ?rootLine,
    },
  };
}

Map<String, Object?> _error({
  required int id,
  required String error,
  required bool isFailure,
  String stackTrace = '',
}) {
  return <String, Object?>{
    'type': 'error',
    'testID': id,
    'error': error,
    'stackTrace': stackTrace,
    'isFailure': isFailure,
  };
}

Map<String, Object?> _testDone({
  required int id,
  required String result,
  bool skipped = false,
  bool hidden = false,
}) {
  return <String, Object?>{
    'type': 'testDone',
    'testID': id,
    'result': result,
    'skipped': skipped,
    'hidden': hidden,
  };
}

void main() {
  group('buildDigest - 集計', () {
    test('成功・スキップ・失敗を数え分ける', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: '成功するテスト'),
        _testDone(id: 1, result: 'success'),
        _testStart(id: 2, name: 'スキップされるテスト'),
        _testDone(id: 2, result: 'success', skipped: true),
        _testStart(id: 3, name: '失敗するテスト'),
        _error(id: 3, error: 'Expected: <1>\n  Actual: <2>', isFailure: true),
        _testDone(id: 3, result: 'failure'),
      ]);

      final TestRunDigest digest = buildDigest(report);

      expect(digest.passed, 1);
      expect(digest.skipped, 1);
      expect(digest.failed, 1);
      expect(digest.total, 3);
      expect(digest.isSuccess, isFalse);
    });

    test('成功した hidden テスト（内部生成）は集計に含めない', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: 'loading /repo/test/foo_test.dart'),
        _testDone(id: 1, result: 'success', hidden: true),
        _testStart(id: 2, name: '本物のテスト'),
        _testDone(id: 2, result: 'success'),
      ]);

      final TestRunDigest digest = buildDigest(report);

      expect(digest.passed, 1);
      expect(digest.total, 1);
      expect(digest.isSuccess, isTrue);
    });

    test('失敗した hidden テスト（ロード失敗・setUpAll）は必ず拾う', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: 'loading /repo/integration_test/pay_tab_cases.dart'),
        _error(
          id: 1,
          error:
              'Failed to load "/repo/integration_test/pay_tab_cases.dart": '
              'Compilation failed',
          isFailure: false,
        ),
        _testDone(id: 1, result: 'error', hidden: true),
      ]);

      final TestRunDigest digest = buildDigest(report);

      expect(digest.failed, 1);
      expect(digest.failures.single.failureClass, FailureClass.env);
    });

    test('JSON として解釈できない行は無視する', () {
      final String report = <String>[
        'Building flutter tool...',
        '{"broken":',
        _line(_testStart(id: 1, name: '成功するテスト')),
        _line(_testDone(id: 1, result: 'success')),
      ].join('\n');

      final TestRunDigest digest = buildDigest(report);

      expect(digest.passed, 1);
      expect(digest.isSuccess, isTrue);
    });
  });

  group('buildDigest - 失敗の内容', () {
    test('Expected / Actual / Which を抜き出す', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: 'Payタブ ログイン済みUIが表示されること'),
        _error(
          id: 1,
          error:
              'Expected: exactly one matching candidate\n'
              '  Actual: _TextWidgetFinder:<zero widgets with text "残高更新">\n'
              '   Which: means none were found but one was expected',
          isFailure: true,
        ),
        _testDone(id: 1, result: 'failure'),
      ]);

      final TestFailureRecord failure = buildDigest(report).failures.single;

      expect(failure.failureClass, FailureClass.assertion);
      expect(failure.expected, 'exactly one matching candidate');
      expect(failure.actual, '_TextWidgetFinder:<zero widgets with text "残高更新">');
      expect(failure.which, 'means none were found but one was expected');
    });

    test('テスト位置をリポジトリ相対パスに正規化する', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: '失敗するテスト', url: 'file:///repo/test/foo_test.dart', line: 42),
        _error(id: 1, error: 'Expected: <1>', isFailure: true),
        _testDone(id: 1, result: 'failure'),
      ]);

      final TestFailureRecord failure = buildDigest(report, rootDir: '/repo').failures.single;

      expect(failure.location, 'test/foo_test.dart:42');
    });

    test('root_url があれば元のテストファイルの位置を優先する', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(
          id: 1,
          name: '失敗するテスト',
          url: 'file:///repo/integration_test/helpers/auth_helper.dart',
          line: 7,
          rootUrl: 'file:///repo/integration_test/pay_tab_cases.dart',
          rootLine: 55,
        ),
        _error(id: 1, error: 'Expected: <1>', isFailure: true),
        _testDone(id: 1, result: 'failure'),
      ]);

      final TestFailureRecord failure = buildDigest(report, rootDir: '/repo').failures.single;

      expect(failure.location, 'integration_test/pay_tab_cases.dart:55');
    });

    test('Windows のパス表記でも相対化できる', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(
          id: 1,
          name: '失敗するテスト',
          url: 'file:///C:/Users/eno49/Documents/flutter/starbucks/test/tool/foo_test.dart',
          line: 157,
        ),
        _error(id: 1, error: 'Expected: <1>', isFailure: true),
        _testDone(id: 1, result: 'failure'),
      ]);

      // rootDir はバックスラッシュ区切りかつドライブレターが小文字。
      // Directory.current.path が返す実際の形に近い。
      final TestFailureRecord failure = buildDigest(
        report,
        rootDir: r'c:\Users\eno49\Documents\flutter\starbucks',
      ).failures.single;

      expect(failure.location, 'test/tool/foo_test.dart:157');
    });

    test('Windows のバックスラッシュ区切りスタックもリポジトリ由来と判定する', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: '失敗するテスト'),
        _error(
          id: 1,
          error: 'Expected: <1>',
          isFailure: true,
          stackTrace:
              'package:matcher                                     expect\n'
              'package:flutter_test/src/widget_tester.dart 473:18  expect\n'
              'test\\tool\\test_report_digest_test.dart 171:7        main.<fn>.<fn>\n',
        ),
        _testDone(id: 1, result: 'failure'),
      ]);

      final TestFailureRecord failure = buildDigest(report).failures.single;

      expect(failure.stackFrames, hasLength(1));
      expect(
        failure.stackFrames.single,
        startsWith('test/tool/test_report_digest_test.dart 171:7'),
      );
    });

    test('リポジトリ由来のスタックフレームを優先して残す', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: '失敗するテスト'),
        _error(
          id: 1,
          error: 'Expected: <1>',
          isFailure: true,
          stackTrace:
              'dart:async/zone.dart 1234:19  _rootRun\n'
              'package:flutter_test/src/widget_tester.dart 470:10  expect\n'
              'integration_test/pay_tab_cases.dart 55:9  main.<fn>\n',
        ),
        _testDone(id: 1, result: 'failure'),
      ]);

      final TestFailureRecord failure = buildDigest(report).failures.single;

      // フレームワーク内部のフレーム（dart:async / package:flutter_test）は
      // 修正箇所の手がかりにならないので落とす。
      expect(failure.stackFrames, hasLength(1));
      expect(failure.stackFrames.single, contains('pay_tab_cases.dart 55:9'));
    });

    test('失敗直前の出力を末尾から拾う', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: '失敗するテスト'),
        <String, Object?>{'type': 'print', 'testID': 1, 'message': '1件目'},
        <String, Object?>{'type': 'print', 'testID': 1, 'message': '2件目'},
        _error(id: 1, error: 'Expected: <1>', isFailure: true),
        _testDone(id: 1, result: 'failure'),
      ]);

      final TestFailureRecord failure = buildDigest(report).failures.single;

      expect(failure.prints, <String>['1件目', '2件目']);
    });
  });

  group('buildDigest - 統合テストの失敗', () {
    // flutter test integration_test/ は LiveTestWidgetsFlutterBinding で動くため、
    // expect の失敗が FlutterError 経由になり、error には定型文しか載らない。
    // 実体（Expected / Actual / expectVisible が添えた画面状態）は print 側に流れる。
    const String exceptionBlock =
        '══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞══════════════\n'
        'The following TestFailure was thrown running a test:\n'
        'Expected: exactly one matching candidate\n'
        '  Actual: _TextWidgetFinder:<zero widgets with text "コード番号">\n'
        '   Which: means none were found but one was expected\n'
        '\n'
        '--- 失敗時の画面状態 ---\n'
        '画面上のテキスト 2 件:\n'
        '  - 支払い\n'
        '  - コード番号を表示\n'
        'This was caught by the test expectation on the following line:\n'
        '  file:///repo/test/helpers/ui_expect.dart line 79\n'
        '══════════════════════════════════════════════════════════════';

    String reportWithBlock(String block) => _report(<Map<String, Object?>>[
      _testStart(id: 1, name: 'Payタブ 支払いFABタップ'),
      <String, Object?>{'type': 'print', 'testID': 1, 'message': 'supabase.auth: INFO: ...'},
      <String, Object?>{'type': 'print', 'testID': 1, 'message': block},
      _error(id: 1, error: 'Test failed. See exception logs above.', isFailure: false),
      _testDone(id: 1, result: 'error'),
    ]);

    test('定型文しか無いときは print の例外ブロックを本文にする', () {
      final TestFailureRecord failure = buildDigest(
        reportWithBlock(exceptionBlock),
      ).failures.single;

      expect(failure.error, contains('zero widgets with text "コード番号"'));
      expect(failure.expected, 'exactly one matching candidate');
      expect(failure.actual, '_TextWidgetFinder:<zero widgets with text "コード番号">');
      // expectVisible が添えた画面状態まで残ること
      expect(failure.error, contains('失敗時の画面状態'));
      expect(failure.error, contains('- コード番号を表示'));
    });

    test('isFailure が false でも assertion に分類する', () {
      final TestFailureRecord failure = buildDigest(
        reportWithBlock(exceptionBlock),
      ).failures.single;

      // 定型文のままだと crash になってしまい、対処の指示を誤る
      expect(failure.failureClass, FailureClass.assertion);
    });

    test('本文へ昇格したら「失敗前の出力」には出さない（重複回避）', () {
      final TestFailureRecord failure = buildDigest(
        reportWithBlock(exceptionBlock),
      ).failures.single;

      expect(failure.prints, isEmpty);
    });

    test('例外ブロックが複数の print に分割されていても本文にまとめる', () {
      // 実機で観測された形。ヘッダーだけの print が独立して届き、
      // 本体と末尾が別の print になる。ヘッダーを含む print を 1 つ拾うだけでは
      // 中身が取れない。
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: 'Payタブ 支払いFABタップ'),
        <String, Object?>{'type': 'print', 'testID': 1, 'message': 'supabase.auth: INFO: ...'},
        <String, Object?>{
          'type': 'print',
          'testID': 1,
          'message': '══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞══',
        },
        <String, Object?>{
          'type': 'print',
          'testID': 1,
          'message':
              'The following TestFailure was thrown running a test:\n'
              'Expected: exactly one matching candidate\n'
              '  Actual: _TextWidgetFinder:<zero widgets with text "コード番号">',
        },
        <String, Object?>{
          'type': 'print',
          'testID': 1,
          'message':
              'This was caught by the test expectation on the following line:\n'
              '  file:///repo/test/helpers/ui_expect.dart line 79',
        },
        _error(id: 1, error: 'Test failed. See exception logs above.', isFailure: false),
        _testDone(id: 1, result: 'error'),
      ]);

      final TestFailureRecord failure = buildDigest(report).failures.single;

      expect(failure.failureClass, FailureClass.assertion);
      expect(failure.expected, 'exactly one matching candidate');
      expect(failure.actual, '_TextWidgetFinder:<zero widgets with text "コード番号">');
      expect(failure.error, contains('ui_expect.dart line 79'));
      // ヘッダーより前のログは本文に混ぜない
      expect(failure.error, isNot(contains('supabase.auth')));
    });

    test('waitUntil のタイムアウトは assertion ではなく timeout のまま', () {
      final String block =
          '══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞══════════════\n'
          'The following TestFailure was thrown running a test:\n'
          '$waitUntilTimeoutMarker text "残高更新" の出現 を待ちましたが…';

      final TestFailureRecord failure = buildDigest(reportWithBlock(block)).failures.single;

      expect(failure.failureClass, FailureClass.timeout);
    });

    test('例外ブロックが無ければ定型文のまま（分類は crash）', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: '何かのテスト'),
        _error(id: 1, error: 'Test failed. See exception logs above.', isFailure: false),
        _testDone(id: 1, result: 'error'),
      ]);

      final TestFailureRecord failure = buildDigest(report).failures.single;

      expect(failure.error, contains('Test failed.'));
      expect(failure.failureClass, FailureClass.crash);
    });
  });

  group('classifyFailure - 失敗の分類', () {
    test('expect の不一致は assertion', () {
      expect(
        classifyFailure(error: 'Expected: <1>\n  Actual: <2>', isFailure: true),
        FailureClass.assertion,
      );
    });

    test('waitUntil のマーカーがあれば TestFailure でも timeout', () {
      expect(
        classifyFailure(
          error: '$waitUntilTimeoutMarker find.text("残高更新") の出現 を待ちましたが…',
          isFailure: true,
        ),
        FailureClass.timeout,
      );
    });

    test('pumpAndSettle のタイムアウトは timeout', () {
      expect(
        classifyFailure(error: 'pumpAndSettle timed out', isFailure: false),
        FailureClass.timeout,
      );
    });

    test('ネットワーク例外は infra（アサーションより優先する）', () {
      expect(
        classifyFailure(
          error: "SocketException: Failed host lookup: 'example.supabase.co'",
          isFailure: false,
        ),
        FailureClass.infra,
      );
      expect(
        classifyFailure(error: 'AuthRetryableFetchException', isFailure: true),
        FailureClass.infra,
      );
    });

    test('初期化・設定の失敗は env', () {
      expect(
        classifyFailure(
          error: "Error: Error when reading 'integration_test/test_config.dart'",
          isFailure: false,
        ),
        FailureClass.env,
      );
      expect(
        classifyFailure(error: 'MissingPluginException(No implementation found)', isFailure: false),
        FailureClass.env,
      );
    });

    test('分類できない例外は crash', () {
      expect(
        classifyFailure(error: 'Bad state: Cannot add to a closed sink', isFailure: false),
        FailureClass.crash,
      );
    });
  });

  group('renderDigest', () {
    test('機械可読なサマリ行を先頭に出す', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: '成功するテスト'),
        _testDone(id: 1, result: 'success'),
        _testStart(id: 2, name: '失敗するテスト'),
        _error(id: 2, error: 'Expected: <1>', isFailure: true),
        _testDone(id: 2, result: 'failure'),
      ]);

      final String rendered = renderDigest(buildDigest(report));

      expect(rendered, startsWith('DIGEST_SUMMARY '));
      expect(rendered, contains('total=2'));
      expect(rendered, contains('passed=1'));
      expect(rendered, contains('failed=1'));
      expect(rendered, contains('classes=assertion:1'));
      expect(rendered, contains('失敗するテスト'));
    });

    test('失敗が無ければ成功と分かる出力にする', () {
      final String report = _report(<Map<String, Object?>>[
        _testStart(id: 1, name: '成功するテスト'),
        _testDone(id: 1, result: 'success'),
      ]);

      final String rendered = renderDigest(buildDigest(report));

      expect(rendered, contains('classes=-'));
      expect(rendered, contains('失敗はありません'));
    });

    test('失敗件数が上限を超えたら省略を明示する', () {
      final List<Map<String, Object?>> events = <Map<String, Object?>>[];
      for (var i = 1; i <= 5; i++) {
        events
          ..add(_testStart(id: i, name: '失敗するテスト$i'))
          ..add(_error(id: i, error: 'Expected: <1>', isFailure: true))
          ..add(_testDone(id: i, result: 'failure'));
      }

      final String rendered = renderDigest(buildDigest(_report(events)), maxFailures: 2);

      expect(rendered, contains('他 3 件は省略'));
    });
  });
}
