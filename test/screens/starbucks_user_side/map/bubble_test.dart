import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/screens/starbucks_user_side/map/bubble.dart';

/// 店舗マップの吹き出し（Bubble）の表示とタップ。
///
/// 期待する挙動は本物のアプリの吹き出し（店名・住所・右端の「>」だけで、
/// 店舗アイコンと「詳細を見る」は無い。吹き出し内のタップで onTap が呼ばれる）。
/// GoogleMap のネイティブ描画と実際のブラウザ起動はここでは確認できない。
void main() {
  Future<void> pumpBubble(
    WidgetTester tester, {
    required double screenWidth,
    VoidCallback? onTap,
  }) async {
    // CustomInfoWindow と同じく、幅は画面幅 - 32・高さは固定の枠に入れ、下端に揃えて置く
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              key: const Key('infoWindowBox'),
              width: screenWidth - 32,
              height: bubbleFrameHeight,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Bubble(storeName: '浅草雷門店', width: screenWidth * 0.7, onTap: onTap),
              ),
            ),
          ),
        ),
      ),
    );
  }

  group('Bubble - 表示内容', () {
    testWidgets('店名・住所・右端の矢印だけを表示し、店舗アイコンと「詳細を見る」は出さない', (tester) async {
      await pumpBubble(tester, screenWidth: 414);

      expect(find.text('浅草雷門店'), findsOneWidget);
      expect(find.textContaining('東京都 中央区'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);

      expect(find.text('詳細を見る'), findsNothing, reason: '本物の吹き出しには「詳細を見る」が無い');
      expect(find.byIcon(Icons.store), findsNothing, reason: '本物の吹き出しには店舗アイコンが無い');
    });

    testWidgets('店名は太字・住所より大きい文字で表示する', (tester) async {
      await pumpBubble(tester, screenWidth: 414);

      final name = tester.widget<Text>(find.text('浅草雷門店'));
      final address = tester.widget<Text>(find.textContaining('東京都 中央区'));
      expect(name.style?.fontWeight, FontWeight.bold);
      expect(address.style?.fontWeight, isNot(FontWeight.bold));
      expect(name.style!.fontSize, greaterThan(address.style!.fontSize!));
    });

    for (final screenWidth in [360.0, 414.0]) {
      testWidgets('画面幅${screenWidth.toInt()}pxでも枠(高さ$bubbleFrameHeight)に収まり、下端に揃う', (tester) async {
        await pumpBubble(tester, screenWidth: screenWidth);

        expect(tester.takeException(), isNull, reason: 'overflow などのレイアウト例外が出ないこと');

        final box = tester.getRect(find.byKey(const Key('infoWindowBox')));
        final bubble = tester.getRect(find.byType(Bubble));
        expect(bubble.top, greaterThanOrEqualTo(box.top));
        expect(bubble.bottom, box.bottom, reason: 'しっぽがマーカーの近くに来るよう下端に揃える');
        expect(bubble.left, greaterThanOrEqualTo(box.left));
        expect(bubble.right, lessThanOrEqualTo(box.right));
      });
    }
  });

  group('Bubble - タップ', () {
    testWidgets('吹き出しの中（店名・住所・矢印のどこでも）をタップすると onTap が呼ばれる', (tester) async {
      var tapCount = 0;
      await pumpBubble(tester, screenWidth: 414, onTap: () => tapCount++);

      await tester.tap(find.text('浅草雷門店'));
      await tester.tap(find.textContaining('東京都 中央区'));
      await tester.tap(find.byIcon(Icons.chevron_right));

      expect(tapCount, 3);
    });

    testWidgets('onTap を渡さなくても例外にならない', (tester) async {
      await pumpBubble(tester, screenWidth: 414);

      await tester.tap(find.text('浅草雷門店'));

      expect(tester.takeException(), isNull);
    });
  });
}
