import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/connectivity_check_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/pay/pay_screen.dart';

import '../../../helpers/tier1_screen.dart';
import '../../../helpers/ui_expect.dart';

/// integration_test/pay_tab_cases.dart の「a. 未認証状態」から降格（Issue #934 ステップ4）。
///
/// ## フェイクの当て方
///
/// Pay 画面の分岐条件は `connectivityCheckProvider`（`Connectivity()` = プラットフォームチャネル）と
/// `authStateProvider`（`Supabase.instance.client.auth.onAuthStateChange`）の 2 つだけ。
/// この 2 つを差し替えれば、実バックエンドなしで分岐を網羅できる。
///
/// 検証しているのは「認証状態に応じて UI が切り替わること」であり、
/// 「実際のログアウト状態から authStateProvider が null を返すこと」ではない。
/// 後者は実バックエンドが要るので Tier2（integration_test/login_flow_cases.dart）に残っている。
List<Override> _overrides({required List<ConnectivityResult> connectivity, required User? user}) =>
    <Override>[
      connectivityCheckProvider.overrideWith(
        (ref) => Stream<List<ConnectivityResult>>.value(connectivity),
      ),
      authStateProvider.overrideWith((ref) => Stream<User?>.value(user)),
    ];

void main() {
  group('Payタブ - 認証状態による表示切り替え', () {
    testWidgets('未認証なら未ログイン用UIが表示され、ログイン済みUIが非表示であること', (tester) async {
      await pumpScreen(
        tester,
        const Pay(),
        overrides: _overrides(
          connectivity: <ConnectivityResult>[ConnectivityResult.wifi],
          user: null,
        ),
      );

      await waitUntil(
        tester,
        find.text('ご利用にはログインが必要です'),
        reason: 'connectivityCheckProvider と authStateProvider が未認証として解決するのを待つ',
      );

      expectVisible(tester, find.text('ご利用にはログインが必要です'), reason: '未認証なのでログインを促す文言が出るはず');
      expectVisible(
        tester,
        find.text('残高更新'),
        matcher: findsNothing,
        reason: '未認証で残高更新が出ていたら、認証状態の判定が誤っている',
      );
      expectVisible(tester, find.text('ログイン'), reason: '未認証時はログインFABが必要');
      expectVisible(tester, find.text('新規会員登録'), reason: '未認証時は新規会員登録FABが必要');
    });

    testWidgets('オフラインなら通信エラーの案内が表示されること', (tester) async {
      await pumpScreen(
        tester,
        const Pay(),
        overrides: _overrides(
          connectivity: <ConnectivityResult>[ConnectivityResult.none],
          user: null,
        ),
      );

      await waitUntil(
        tester,
        find.text('通信エラーが発生しました。'),
        reason: 'connectivityCheckProvider がオフラインとして解決するのを待つ',
      );

      expectVisible(tester, find.text('インターネット接続をご確認の上、再度お試しください'), reason: 'オフライン時は復旧手順の案内が必要');
      expectVisible(tester, find.text('もう一度試す'), reason: '再接続ボタンが必要');
      expectVisible(
        tester,
        find.text('ご利用にはログインが必要です'),
        matcher: findsNothing,
        reason: 'オフライン時は認証状態の分岐まで進んではいけない',
      );
    });
  });
}
