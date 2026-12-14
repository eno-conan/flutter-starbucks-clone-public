import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/screens/starbucks_user_side/inbox/main.dart';

import '../../../helpers/tier1_screen.dart';
import '../../../helpers/ui_expect.dart';

/// integration_test/inbox_cases.dart から降格（Issue #934 ステップ4）。
///
/// Inbox 画面は TabController によるタブ切り替えだけで、バックエンドを参照しない。
void main() {
  group('Inbox画面 - 表示内容', () {
    testWidgets('ヘッダーと2つのタブが表示されること', (tester) async {
      await pumpScreen(tester, const InboxTopPage());

      expectVisible(tester, find.text('Inbox'), reason: 'Inboxヘッダーが見つかりません');
      expectVisible(tester, find.text("What's New"), reason: '1つ目のタブが必要');
      expectVisible(tester, find.text('Message'), reason: '2つ目のタブが必要');
      expectVisible(tester, find.text('タブ1のコンテンツ'), reason: '初期表示タブのコンテンツが見つかりません');
    });
  });
}
