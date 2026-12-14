import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/provider/e_ticket_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/home/widgets/navigation_bar.dart';

/// WCAG 2.x のコントラスト比。[foreground] は不透明な色であること。
double _contrastRatio(Color foreground, Color background) {
  final lighter = foreground.computeLuminance() > background.computeLuminance()
      ? foreground
      : background;
  final darker = lighter == foreground ? background : foreground;
  return (lighter.computeLuminance() + 0.05) / (darker.computeLuminance() + 0.05);
}

void main() {
  group('IconTextGoETicketScreen', () {
    testWidgets('チケット枚数バッジの数字が、緑の背景と4.5:1以上のコントラストで表示されること', (tester) async {
      // Arrange & Act: 利用可能なチケットが 3 枚ある状態
      await tester.pumpWidget(
        ProviderScope(
          overrides: [availableTicketCountProvider.overrideWithValue(3)],
          child: const MaterialApp(home: Scaffold(body: IconTextGoETicketScreen())),
        ),
      );

      // Assert: バッジ（数字を直接包む、背景色つきの Container）の背景と、数字の色を比べる。
      // 画素の測定（CustomMinimumContrastGuideline）は、小さな数字の周囲の白い余白を拾って
      // 実際より高い比を返してしまうため、ウィジェットが持つ色から計算する。
      final badge = tester.widget<Container>(
        find.ancestor(
          of: find.text('3'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                (widget.decoration! as BoxDecoration).color != null,
          ),
        ),
      );
      final background = (badge.decoration! as BoxDecoration).color!;
      final textColor = tester.widget<Text>(find.text('3')).style!.color!;

      expect(
        _contrastRatio(textColor, background),
        greaterThanOrEqualTo(4.5),
        reason: 'バッジの文字色 $textColor と背景色 $background',
      );
    });
  });
}
