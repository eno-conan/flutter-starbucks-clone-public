import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/core/services/order_dialog_coordinator.dart';

import '../../helpers/tier1_screen.dart';

/// 期待する挙動（Issue #1262）: 決済のエラーダイアログに、同じ一文を 2 回出さない。
/// 一般的な失敗は 1 回だけ、理由つきの失敗は「前置き + 理由」を出す。
void main() {
  const prefix = '決済処理中にエラーが発生しました';

  Future<void> openError(WidgetTester tester, String message) async {
    await pumpScreen(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => OrderDialogCoordinator.showSettlementError(context, message),
            child: const Text('開く'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();
  }

  group('OrderDialogCoordinator.showSettlementError', () {
    testWidgets('一般的な失敗の文言は、1 回だけ出ること', (tester) async {
      await openError(tester, prefix);

      expect(find.textContaining(prefix), findsOneWidget);
      expect(find.text(prefix), findsOneWidget, reason: '重複させず、そのまま 1 回');
    });

    testWidgets('理由つきの失敗は、前置きと理由を出すこと', (tester) async {
      await openError(tester, 'オーダーは、1時間で3回までです。');

      expect(find.textContaining(prefix), findsOneWidget);
      expect(find.textContaining('オーダーは、1時間で3回までです。'), findsOneWidget);
    });

    testWidgets('店舗情報など、別の理由も前置きつきで出すこと', (tester) async {
      await openError(tester, '店舗情報が登録されていません');

      expect(find.textContaining('$prefix\n店舗情報が登録されていません'), findsOneWidget);
    });
  });
}
