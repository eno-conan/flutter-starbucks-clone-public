import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:testingapp/config/app_initializer.dart';
import 'package:testingapp/config/app_router.dart';
import 'package:testingapp/screens/starbucks_user_side/pay/pay_screen.dart';

import '../test/helpers/ui_expect.dart';
import 'helpers/auth_helper.dart';

/// Payタブをテストするための最小アプリ。
/// AppRouter.routes を再利用するため StatefulShellRoute が正しく解決される。
Widget buildPayTestApp() => ProviderScope(
  child: MaterialApp.router(
    routerConfig: GoRouter(initialLocation: Pay.routeName, routes: AppRouter.routes),
  ),
);

/// 認証状態の解決（connectivityCheckProvider + authStateProvider）を待つ上限。
const Duration _authResolveTimeout = Duration(seconds: 20);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  setUpAll(() async {
    // Firebase・Supabase・Google Sign-In の初期化（1回のみ）
    await AppInitializer.initializeApp();
  });

  // 「a. 未認証状態」は test/screens/starbucks_user_side/pay/pay_screen_test.dart へ降格した（Issue #934 ステップ4）。
  // 実バックエンドに依存しない UI 分岐なので、Provider を差し替えれば Widget テストで検証できる。
  group('Payタブ - 認証状態による表示切り替え', () {
    group('b. 認証済み状態', () {
      setUpAll(() async {
        await AuthHelper.loginOnce();
      });

      tearDownAll(() async {
        await AuthHelper.logoutTestUser();
      });

      testWidgets('ログイン済みUIが表示され、未ログイン用UIが非表示であること', (tester) async {
        await tester.pumpWidget(buildPayTestApp());

        await waitUntil(
          tester,
          find.text('残高更新'),
          timeout: _authResolveTimeout,
          reason: 'connectivityCheckProvider と authStateProvider が認証済みとして解決するのを待つ',
        );

        expectVisible(tester, find.text('残高更新'), reason: '認証済みなので残高更新が出るはず');
        expectVisible(
          tester,
          find.text('ご利用にはログインが必要です'),
          matcher: findsNothing,
          reason: '認証済みでログイン促しが出ていたら、認証状態の判定が誤っている',
        );
      });

      testWidgets('ログイン済み：支払いFABタップ→支払い画面遷移・QRコード表示・コード番号ダイアログを確認', (tester) async {
        await tester.pumpWidget(buildPayTestApp());

        await waitUntil(
          tester,
          find.text('残高更新'),
          timeout: _authResolveTimeout,
          reason: 'Payタブが認証済み状態で描画され、FABをタップできるようになるのを待つ',
        );

        // FAB「支払い」をタップ
        await tester.tap(find.text('支払い'));

        // ② QRコードが表示されること（＝支払い画面への遷移完了）
        await waitUntil(tester, find.byType(QrImageView), reason: '支払い画面へ遷移し QR コードが描画されるのを待つ');

        // 遷移アニメーションの完了を待つ。
        //
        // waitUntil は条件が成立した瞬間に返るため、この時点では遷移が進行中で
        // 前の画面（Payタブ）もツリーに残っている。実際、これを入れずに
        // find.text('支払い') を findsOneWidget で検証すると
        // FAB のラベル（fontSize 18）と支払い画面のヘッダー（fontSize 28）の
        // 2 件が見つかって落ちる。
        //
        // 禁止しているのは pumpAndSettle の第1引数をタイムアウトのつもりで
        // 使うことであって、アニメーション完了待ちとしての pumpAndSettle() は
        // 正しい使い方。waitUntil は「出現したか」、pumpAndSettle() は
        // 「UI が安定したか」で役割が違う。
        await tester.pumpAndSettle();

        // ① ヘッダーテキスト「支払い」が表示されること
        expectVisible(tester, find.text('支払い'), reason: '遷移後は支払い画面のヘッダーだけが残るはず（FABのラベルは消える）');

        // ③ 「コード番号を表示」テキストが表示されること
        expectVisible(tester, find.text('コード番号を表示'), reason: 'QRの代替手段としてコード番号表示への導線が必要');

        // ④ 「コード番号を表示」をタップ
        await tester.tap(find.text('コード番号を表示'));

        // (1) ダイアログが表示される
        await waitUntil(tester, find.byType(AlertDialog), reason: 'コード番号ダイアログが開くのを待つ');

        // (2) 「コード番号」ラベルと、具体的なコードが表示される
        expectVisible(tester, find.text('コード番号'), reason: 'ダイアログ内にコード番号のラベルが必要');
        expectVisible(
          tester,
          find.byType(SelectableText),
          matcher: findsAtLeastNWidgets(1),
          reason: 'コード番号は選択・コピーできる必要がある',
        );

        // (3) 「閉じる」をタップするとダイアログが消える
        await tester.tap(find.text('閉じる'));
        await waitUntilGone(tester, find.byType(AlertDialog), reason: '「閉じる」でダイアログが閉じるのを待つ');
      });
    });
  });
}
