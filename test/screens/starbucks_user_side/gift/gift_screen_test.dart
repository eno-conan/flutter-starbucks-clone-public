import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/screens/starbucks_user_side/gift/gift_screen.dart';

import '../../../helpers/tier1_screen.dart';
import '../../../helpers/ui_expect.dart';

/// integration_test/gift_tab_cases.dart から降格（Issue #934 ステップ4）。
///
/// Gift 画面は Supabase / Firebase を一切参照しない静的な表示のみなので、
/// 実機もフェイクも要らずそのまま Widget テストで検証できる。
void main() {
  group('Giftタブ - 表示内容', () {
    testWidgets('ヘッダーとeGift・Digital Cardセクションが表示されること', (tester) async {
      await pumpScreen(tester, const Gift());

      // 「Gift」はボトムナビのタブラベルとしても表示されるため、
      // FixedHeaderCommonComponent のヘッダー(fontSize:28)であることまで絞り込んで判定する。
      // Tier1 ではボトムナビを描画しないが、ヘッダーであることを確かめる意図は変わらないので条件は残す。
      final headerFinder = find.byWidgetPredicate(
        (widget) => widget is Text && widget.data == 'Gift' && widget.style?.fontSize == 28,
      );
      expectVisible(tester, headerFinder, reason: 'Giftヘッダーが見つかりません');
      expectVisible(tester, find.text('Starbucks eGift'), reason: 'eGiftセクションの見出しが必要');
      expectVisible(tester, find.text('eGiftを贈る'), reason: 'eGift作成への導線が必要');
      expectVisible(tester, find.text('Digital Card Gift'), reason: 'Digital Cardセクションの見出しが必要');
      expectVisible(tester, find.text('Digital Cardを贈る'), reason: 'Digital Card作成への導線が必要');
    });
  });
}
