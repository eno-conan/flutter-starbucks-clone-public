import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/test_report_digest.dart';

/// テスト失敗時に「何が NG だったか」を判断できるだけの情報を添えるヘルパー群。
///
/// 素の `expect(find.text('残高更新'), findsOneWidget)` が落ちたときに得られるのは
/// 「zero widgets with text "残高更新"」だけで、**画面に何が出ていたのか**が分からない。
/// ここのヘルパーは失敗メッセージにそのときの画面状態を必ず添える。
///
/// 待機についても同様で、`pumpAndSettle(Duration)` は第 1 引数がタイムアウトではなく
/// フレーム間隔であるうえ、タイムアウトしても「何を待っていたのか」を残さない。
/// [waitUntil] は待機を時間ではなく条件で表現し、失敗時に待機対象を出力する。

/// 失敗メッセージに載せるテキストの最大件数。
const int _maxReportedTexts = 40;

/// 1 件あたりのテキストの最大文字数。
const int _maxTextChars = 80;

/// 現在ツリー上に描画されているテキストをすべて収集する。
///
/// offstage のウィジェットは含めない（「そのとき見えていたもの」を示すため）。
/// 重複はあえて残す。`findsOneWidget` が「2 件見つかった」で落ちる状況を
/// そのまま観測できるようにするため。
List<String> visibleTexts(WidgetTester tester) {
  final List<String> texts = <String>[];

  for (final Text widget in tester.widgetList<Text>(find.byType(Text))) {
    final String? value = widget.data ?? widget.textSpan?.toPlainText();
    if (value != null && value.trim().isNotEmpty) {
      texts.add(value.trim());
    }
  }

  for (final SelectableText widget in tester.widgetList<SelectableText>(
    find.byType(SelectableText),
  )) {
    final String? value = widget.data ?? widget.textSpan?.toPlainText();
    if (value != null && value.trim().isNotEmpty) {
      texts.add(value.trim());
    }
  }

  return texts;
}

/// 失敗メッセージに添えるための画面状態の要約。
String describeScreen(WidgetTester tester) {
  final List<String> texts = visibleTexts(tester);
  if (texts.isEmpty) {
    return '画面上にテキストがありません（未描画・ローディング中・別画面の可能性）。';
  }

  final StringBuffer buffer = StringBuffer('画面上のテキスト ${texts.length} 件:');
  for (final String text in texts.take(_maxReportedTexts)) {
    buffer.write('\n  - ${_ellipsize(text)}');
  }
  if (texts.length > _maxReportedTexts) {
    buffer.write('\n  - …他 ${texts.length - _maxReportedTexts} 件');
  }
  return buffer.toString();
}

/// [expect] と同じだが、失敗時に「そのとき画面に何が出ていたか」を必ず添える。
///
/// [matcher] を省略すると [findsOneWidget]。[reason] にはそのアサーションの
/// 意図（何を確かめたいのか）を書く。
///
/// 画面状態の組み立ては失敗時にしか行わない。
void expectVisible(WidgetTester tester, Finder finder, {Matcher? matcher, String? reason}) {
  final Matcher effective = matcher ?? findsOneWidget;
  final bool matched = effective.matches(finder, <Object?, Object?>{});
  expect(finder, effective, reason: matched ? reason : _failureReason(tester, reason));
}

/// [finder] が一致するまでフレームを進める。
///
/// `pumpAndSettle(Duration)` の代替。タイムアウトした場合、何を待っていたのか・
/// どれだけ待ったのか・そのとき画面に何があったのかを失敗メッセージに残す。
Future<void> waitUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 10),
  Duration interval = const Duration(milliseconds: 250),
  String? reason,
}) {
  return _pollUntil(
    tester,
    finder,
    timeout: timeout,
    interval: interval,
    reason: reason,
    expectation: '${finder.description} の出現',
    isSatisfied: () => finder.evaluate().isNotEmpty,
  );
}

/// [finder] が一致しなくなるまでフレームを進める。
///
/// ダイアログを閉じる・ローディングが消えるといった「消滅」の待機に使う。
Future<void> waitUntilGone(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 10),
  Duration interval = const Duration(milliseconds: 250),
  String? reason,
}) {
  return _pollUntil(
    tester,
    finder,
    timeout: timeout,
    interval: interval,
    reason: reason,
    expectation: '${finder.description} の消滅',
    isSatisfied: () => finder.evaluate().isEmpty,
  );
}

Future<void> _pollUntil(
  WidgetTester tester,
  Finder finder, {
  required Duration timeout,
  required Duration interval,
  required String? reason,
  required String expectation,
  required bool Function() isSatisfied,
}) async {
  assert(interval > Duration.zero, 'interval には正の値を指定してください');

  final int attempts = timeout <= Duration.zero
      ? 1
      : (timeout.inMilliseconds / interval.inMilliseconds).ceil();
  final Stopwatch stopwatch = Stopwatch()..start();

  for (var i = 0; i < attempts; i++) {
    if (isSatisfied()) {
      await tester.pump();
      return;
    }
    await tester.pump(interval);
  }

  // 最後の pump のあとにも一度だけ確認する。
  if (isSatisfied()) {
    await tester.pump();
    return;
  }
  stopwatch.stop();

  // waitUntilTimeoutMarker は tool/src/test_report_digest.dart が失敗を
  // timeout として分類するための目印。文言に依存した曖昧な照合を避けるため、
  // 定数を共有して二重管理にしない。
  fail(
    '$waitUntilTimeoutMarker $expectation を待ちましたが、条件を満たしませんでした。\n'
    '${reason == null ? '' : '  意図: $reason\n'}'
    '  待機設定: $attempts 回 × ${interval.inMilliseconds}ms（上限 ${timeout.inMilliseconds}ms）\n'
    '  実経過: ${stopwatch.elapsedMilliseconds}ms\n'
    '  （実経過は実時間。Widget テストは擬似時間で進むため短く出る）\n'
    '\n--- タイムアウト時の画面状態 ---\n'
    '${describeScreen(tester)}',
  );
}

String _failureReason(WidgetTester tester, String? reason) {
  final StringBuffer buffer = StringBuffer();
  if (reason != null) {
    buffer.writeln(reason);
  }
  buffer.writeln();
  buffer.writeln('--- 失敗時の画面状態 ---');
  buffer.write(describeScreen(tester));
  return buffer.toString();
}

String _ellipsize(String text) {
  if (text.length <= _maxTextChars) {
    return text;
  }
  return '${text.substring(0, _maxTextChars)}…';
}
