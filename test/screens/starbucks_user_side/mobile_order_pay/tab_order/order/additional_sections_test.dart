import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/constants/design_tokens.g.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/order/additional_sections.dart';

/// 注文確認画面は CustomScrollView の中に置くため、同じ形で描画する。
Widget _host() {
  return const MaterialApp(
    home: Scaffold(body: CustomScrollView(slivers: [CheckBoxPaperBag()])),
  );
}

void main() {
  group('CheckBoxPaperBag', () {
    testWidgets('チェックボックスが文言の左側に、未チェックで表示されること', (tester) async {
      await tester.pumpWidget(_host());

      final checkbox = find.byType(Checkbox);
      final label = find.text('ペーパーバッグを利用する');
      expect(checkbox, findsOneWidget);
      expect(label, findsOneWidget);
      expect(tester.widget<Checkbox>(checkbox).value, isFalse);
      expect(tester.getCenter(checkbox).dx, lessThan(tester.getCenter(label).dx));
    });

    testWidgets('チェック時の色が、共通の主要色（action.primary）であること', (tester) async {
      await tester.pumpWidget(_host());

      final checkbox = tester.widget<Checkbox>(find.byType(Checkbox));

      expect(checkbox.activeColor, DesignTokens.colorSemanticActionPrimary);
    });

    testWidgets('チェックボックスも文言もタップでき、タップするたびに切り替わること', (tester) async {
      await tester.pumpWidget(_host());
      bool isChecked() => tester.widget<Checkbox>(find.byType(Checkbox)).value!;

      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      expect(isChecked(), isTrue);

      await tester.tap(find.text('ペーパーバッグを利用する'));
      await tester.pump();
      expect(isChecked(), isFalse);
    });
  });
}
