import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/shared/widgets/dialogs/app_dialog.dart';

/// ボタンを押すと [open] を実行するだけの最小の画面。
Widget _host(Future<void> Function(BuildContext context) open) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(onPressed: () => open(context), child: const Text('開く')),
      ),
    ),
  );
}

void main() {
  group('showAppConfirmDialog', () {
    testWidgets('タイトル・本文・2つのボタンが表示される', (tester) async {
      await tester.pumpWidget(
        _host((context) => showAppConfirmDialog(context, title: 'タイトル', message: '本文')),
      );

      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();

      expect(find.text('タイトル'), findsOneWidget);
      expect(find.text('本文'), findsOneWidget);
      expect(find.text('キャンセル'), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);
    });

    testWidgets('OK を押すと true で閉じる', (tester) async {
      bool? result;
      await tester.pumpWidget(
        _host((context) async {
          result = await showAppConfirmDialog(context, title: 'タイトル');
        }),
      );

      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(result, isTrue);
      expect(find.text('タイトル'), findsNothing);
    });

    testWidgets('キャンセルを押すと false で閉じる', (tester) async {
      bool? result;
      await tester.pumpWidget(
        _host((context) async {
          result = await showAppConfirmDialog(context, title: 'タイトル');
        }),
      );

      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();

      expect(result, isFalse);
    });

    testWidgets('ボタンのラベルを差し替えられる', (tester) async {
      await tester.pumpWidget(
        _host(
          (context) =>
              showAppConfirmDialog(context, title: 'タイトル', confirmLabel: '削除する', cancelLabel: '後で'),
        ),
      );

      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();

      expect(find.text('削除する'), findsOneWidget);
      expect(find.text('後で'), findsOneWidget);
    });

    testWidgets('barrierDismissible: false ならダイアログ外タップで閉じない', (tester) async {
      await tester.pumpWidget(
        _host((context) => showAppConfirmDialog(context, title: 'タイトル', barrierDismissible: false)),
      );

      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();

      expect(find.text('タイトル'), findsOneWidget);
    });
  });

  group('showAppChoiceDialog', () {
    Future<void> openChoice(WidgetTester tester, void Function(String? value) onResult) async {
      await tester.pumpWidget(
        _host((context) async {
          onResult(
            await showAppChoiceDialog<String>(
              context,
              title: 'カートに商品があります',
              message: '追加するか置き換えるかを選んでください。',
              primaryLabel: '追加する',
              primaryValue: 'add',
              secondaryLabel: '置き換える',
              secondaryValue: 'replace',
            ),
          );
        }),
      );
      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();
    }

    testWidgets('タイトル・本文・3つのボタンが表示される', (tester) async {
      await openChoice(tester, (_) {});

      expect(find.text('カートに商品があります'), findsOneWidget);
      expect(find.text('追加するか置き換えるかを選んでください。'), findsOneWidget);
      expect(find.text('キャンセル'), findsOneWidget);
      expect(find.text('置き換える'), findsOneWidget);
      expect(find.text('追加する'), findsOneWidget);
    });

    testWidgets('3つのボタンは、狭い画面でも縦に並ばず1行に右寄せで並ぶ', (tester) async {
      // Arrange: 幅360の端末
      tester.view.physicalSize = const Size(360, 640) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Act
      await openChoice(tester, (_) {});

      // Assert: 3つとも同じ高さ（1行）で、左から キャンセル → 置き換える → 追加する の順
      final cancel = tester.getTopLeft(find.text('キャンセル'));
      final replace = tester.getTopLeft(find.text('置き換える'));
      final add = tester.getTopLeft(find.text('追加する'));
      expect(replace.dy, cancel.dy);
      expect(add.dy, cancel.dy);
      expect(cancel.dx, lessThan(replace.dx));
      expect(replace.dx, lessThan(add.dx));
      expect(tester.takeException(), isNull);
    });

    testWidgets('主の選択肢を押すと primaryValue で閉じる', (tester) async {
      String? result;
      await openChoice(tester, (value) => result = value);

      await tester.tap(find.text('追加する'));
      await tester.pumpAndSettle();

      expect(result, 'add');
    });

    testWidgets('副の選択肢を押すと secondaryValue で閉じる', (tester) async {
      String? result;
      await openChoice(tester, (value) => result = value);

      await tester.tap(find.text('置き換える'));
      await tester.pumpAndSettle();

      expect(result, 'replace');
    });

    testWidgets('キャンセルを押すと null で閉じる', (tester) async {
      var called = false;
      String? result = 'unset';
      await openChoice(tester, (value) {
        called = true;
        result = value;
      });

      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();

      expect(called, isTrue);
      expect(result, isNull);
    });
  });

  group('showAppAlertDialog', () {
    testWidgets('OK のみが表示され、押すと閉じる', (tester) async {
      await tester.pumpWidget(
        _host((context) => showAppAlertDialog(context, title: 'エラー', message: '失敗しました')),
      );

      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();

      expect(find.text('エラー'), findsOneWidget);
      expect(find.text('失敗しました'), findsOneWidget);
      expect(find.text('キャンセル'), findsNothing);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(find.text('エラー'), findsNothing);
    });

    testWidgets('長い本文が折り返される（softwrap: true）', (tester) async {
      final longMessage = 'とても長いメッセージ' * 20;
      await tester.pumpWidget(
        _host((context) => showAppAlertDialog(context, title: 'タイトル', message: longMessage)),
      );

      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();

      final text = tester.widget<Text>(find.text(longMessage));
      expect(text.softWrap, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
