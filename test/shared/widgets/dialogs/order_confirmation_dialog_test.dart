import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/shared/widgets/dialogs/order_confirmation_dialog.dart';

// 期待する挙動（出どころ: Issue #1209 での決定、設計書 0006 の 3.6）:
// 注文後すぐに調理を始めるため、注文確定前のダイアログで「キャンセルできません」と伝える。
const _cancelNotice = '注文確定後は、すぐに調理を始めるため、キャンセルできません。';

/// ボタンを押すと注文確認ダイアログを開くだけの最小の画面。
Widget _host(Future<void> Function() processSettlement) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => showOrderConfirmationDialog(context, processSettlement, null),
          child: const Text('開く'),
        ),
      ),
    ),
  );
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('開く'));
  await tester.pumpAndSettle();
}

void main() {
  group('showOrderConfirmationDialog', () {
    testWidgets('注文後はキャンセルできないことを、確定前に表示する', (tester) async {
      await tester.pumpWidget(_host(() async {}));
      await _open(tester);

      expect(find.text('注文を確定します'), findsOneWidget);
      expect(find.text(_cancelNotice), findsOneWidget);
    });

    testWidgets('狭い端末（360px）でも、注意書きが折り返され、はみ出さない', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_host(() async {}));
      await _open(tester);

      expect(tester.takeException(), isNull);
      // 1 行の文（同じ 14px の「利用店舗」）より背が高ければ、複数行に折り返している
      final oneLineHeight = tester.getSize(find.text('利用店舗')).height;
      final noticeHeight = tester.getSize(find.text(_cancelNotice)).height;
      expect(noticeHeight, greaterThan(oneLineHeight * 1.5));
    });

    testWidgets('OK を押すと、注文の処理を実行してダイアログを閉じる', (tester) async {
      var processed = false;
      await tester.pumpWidget(_host(() async => processed = true));
      await _open(tester);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(processed, isTrue);
      expect(find.text('注文を確定します'), findsNothing);
    });

    testWidgets('「キャンセル」を押すと、注文の処理を実行せずにダイアログを閉じる', (tester) async {
      var processed = false;
      await tester.pumpWidget(_host(() async => processed = true));
      await _open(tester);

      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();

      expect(processed, isFalse);
      expect(find.text('注文を確定します'), findsNothing);
    });
  });
}
