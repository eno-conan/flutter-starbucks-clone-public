import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/test_report_digest.dart';
import 'ui_expect.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

/// [action] を実行し、投げられた失敗を返す。成功した場合は null。
///
/// `expectLater(future, throwsA(...))` に await していない Future を渡すと、
/// `waitUntil` 内部の `tester.pump()` が flutter_test のガードに引っかかる
/// （Guarded function conflict）。await して受け取る形にする必要がある。
Future<Object?> _captureFailure(Future<void> Function() action) async {
  try {
    await action();
  } catch (error) {
    return error;
  }
  return null;
}

/// 投げられた失敗のメッセージを取り出す。
String _messageOf(Object? error) => error is TestFailure ? error.message ?? '' : '$error';

/// 一定時間後に表示テキストが切り替わるウィジェット。
///
/// `FutureBuilder` を build 内で組むと再ビルドのたびに future が作り直されて
/// 完了しないため、State で 1 回だけタイマーを張る。
class _ToggleText extends StatefulWidget {
  const _ToggleText({required this.before, required this.after, required this.delay});

  final String before;
  final String after;
  final Duration delay;

  @override
  State<_ToggleText> createState() => _ToggleTextState();
}

class _ToggleTextState extends State<_ToggleText> {
  bool _switched = false;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(widget.delay, () {
      if (mounted) {
        setState(() {
          _switched = true;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) => Text(_switched ? widget.after : widget.before);
}

void main() {
  group('visibleTexts', () {
    testWidgets('Text と SelectableText を収集する', (tester) async {
      await tester.pumpWidget(
        _wrap(const Column(children: <Widget>[Text('残高更新'), SelectableText('1234-5678')])),
      );

      expect(visibleTexts(tester), containsAll(<String>['残高更新', '1234-5678']));
    });

    testWidgets('空白だけのテキストは無視する', (tester) async {
      await tester.pumpWidget(_wrap(const Column(children: <Widget>[Text('   '), Text('本文')])));

      expect(visibleTexts(tester), <String>['本文']);
    });

    testWidgets('重複を残す（findsOneWidget が複数一致で落ちる状況を観測するため）', (tester) async {
      await tester.pumpWidget(_wrap(const Column(children: <Widget>[Text('支払い'), Text('支払い')])));

      expect(visibleTexts(tester).where((String t) => t == '支払い'), hasLength(2));
    });
  });

  group('describeScreen', () {
    testWidgets('テキストが無いときはその旨を返す', (tester) async {
      await tester.pumpWidget(_wrap(const SizedBox.shrink()));

      expect(describeScreen(tester), contains('画面上にテキストがありません'));
    });

    testWidgets('件数とテキストを列挙する', (tester) async {
      await tester.pumpWidget(_wrap(const Column(children: <Widget>[Text('残高更新'), Text('支払い')])));

      final String description = describeScreen(tester);

      expect(description, contains('画面上のテキスト 2 件'));
      expect(description, contains('- 残高更新'));
      expect(description, contains('- 支払い'));
    });
  });

  group('expectVisible', () {
    testWidgets('一致するときは失敗しない', (tester) async {
      await tester.pumpWidget(_wrap(const Text('残高更新')));

      expectVisible(tester, find.text('残高更新'), reason: '表示されているはず');
    });

    testWidgets('matcher を差し替えられる', (tester) async {
      await tester.pumpWidget(_wrap(const Text('残高更新')));

      expectVisible(tester, find.text('ご利用にはログインが必要です'), matcher: findsNothing);
    });

    testWidgets('失敗時に画面上のテキストと意図を添える', (tester) async {
      await tester.pumpWidget(
        _wrap(const Column(children: <Widget>[Text('ご利用にはログインが必要です'), Text('ログイン')])),
      );

      expect(
        () => expectVisible(tester, find.text('残高更新'), reason: '認証済みなので残高更新が出るはず'),
        throwsA(
          isA<TestFailure>().having(
            (TestFailure failure) => failure.message ?? '',
            'message',
            allOf(<Matcher>[
              contains('認証済みなので残高更新が出るはず'),
              contains('失敗時の画面状態'),
              // 素の expect では得られない「実際に出ていたもの」
              contains('ご利用にはログインが必要です'),
              contains('ログイン'),
            ]),
          ),
        ),
      );
    });
  });

  group('waitUntil', () {
    testWidgets('後から出現する要素を待てる', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const _ToggleText(before: '読み込み中', after: '残高更新', delay: Duration(milliseconds: 500)),
        ),
      );

      await waitUntil(tester, find.text('残高更新'), timeout: const Duration(seconds: 2));

      expectVisible(tester, find.text('残高更新'));
    });

    testWidgets('タイムアウト時に待機対象・意図・画面状態を出す', (tester) async {
      await tester.pumpWidget(_wrap(const Text('別の画面')));

      final Object? error = await _captureFailure(
        () => waitUntil(
          tester,
          find.text('来ない要素'),
          timeout: const Duration(milliseconds: 300),
          interval: const Duration(milliseconds: 100),
          reason: '出現するはずの要素を待つ',
        ),
      );

      expect(error, isA<TestFailure>());
      final String message = _messageOf(error);
      expect(message, contains(waitUntilTimeoutMarker));
      expect(message, contains('来ない要素'), reason: '何を待っていたのかが分かること');
      expect(message, contains('出現するはずの要素を待つ'), reason: '待機の意図が分かること');
      expect(message, contains('タイムアウト時の画面状態'));
      expect(message, contains('別の画面'), reason: '実際に出ていたものが分かること');
    });

    testWidgets('タイムアウトはダイジェスト側で timeout に分類される', (tester) async {
      await tester.pumpWidget(_wrap(const Text('別の画面')));

      final Object? error = await _captureFailure(
        () => waitUntil(
          tester,
          find.text('来ない要素'),
          timeout: const Duration(milliseconds: 200),
          interval: const Duration(milliseconds: 100),
        ),
      );

      // ヘルパーとダイジェストの分類が実際につながっていることを確認する。
      // どちらか片方だけ直しても壊れるように、ここで結合を固定する。
      expect(classifyFailure(error: _messageOf(error), isFailure: true), FailureClass.timeout);
    });
  });

  group('waitUntilGone', () {
    testWidgets('消えるまで待てる', (tester) async {
      await tester.pumpWidget(
        _wrap(const _ToggleText(before: 'ローディング', after: '完了', delay: Duration(milliseconds: 500))),
      );

      await waitUntilGone(tester, find.text('ローディング'), timeout: const Duration(seconds: 2));

      expectVisible(tester, find.text('完了'));
    });

    testWidgets('消えないときはタイムアウトする', (tester) async {
      await tester.pumpWidget(_wrap(const Text('消えない要素')));

      final Object? error = await _captureFailure(
        () => waitUntilGone(
          tester,
          find.text('消えない要素'),
          timeout: const Duration(milliseconds: 200),
          interval: const Duration(milliseconds: 100),
        ),
      );

      expect(error, isA<TestFailure>());
      expect(_messageOf(error), contains(waitUntilTimeoutMarker));
    });
  });
}
