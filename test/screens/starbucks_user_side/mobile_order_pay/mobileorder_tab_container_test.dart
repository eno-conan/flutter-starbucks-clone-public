import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/connectivity_check_provider.dart';
import 'package:testingapp/provider/store_wait_time_provider.dart';
import 'package:testingapp/provider/supabase_client_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/mobileorder_tab_container.dart';

import '../../../helpers/tier1_screen.dart';
import '../../../helpers/ui_expect.dart';

/// Order タブの未認証表示（Issue #934 ステップ4）。
///
/// Pay 画面と同じ `ご利用にはログインが必要です` を出すが、これまで Tier1 では
/// アサートされていなかった。Tier2 の `home_mobileorder_tab_cases.dart` が
/// 担保しているのは「未認証時にオーダー画面へ遷移すること」であって、
/// ゲスト画面の表示内容そのものではない。
///
/// ## フェイクの当て方
///
/// Pay 画面は `connectivityCheckProvider` と `authStateProvider` の 2 つで足りたが、
/// この画面はさらに 2 つ差し替えが要る。
///
/// - `supabaseClientProvider` — `initState` → `_fetchUserOrders()` が
///   `auth.currentUser?.id` を読む。未認証（null）なら早期 return するので
///   `orderRepositoryProvider` までは到達しない
/// - `storeWaitTimeProvider` — `initState` の postFrameCallback が
///   `fetchStoreWaitTimes()` を呼び、Supabase RPC を叩く
class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

/// `fetchStoreWaitTimes()` だけを無効化する。`build()` は本物のまま
/// （空の `StoreWaitTimeState` を返す）なので、状態の形は本番と変わらない。
class _FakeStoreWaitTimeNotifier extends StoreWaitTimeNotifier {
  @override
  Future<void> fetchStoreWaitTimes() async {}
}

void main() {
  late _MockSupabaseClient supabaseClient;
  late _MockGoTrueClient goTrueClient;

  setUp(() {
    supabaseClient = _MockSupabaseClient();
    goTrueClient = _MockGoTrueClient();
    when(() => supabaseClient.auth).thenReturn(goTrueClient);
    when(() => goTrueClient.currentUser).thenReturn(null);
  });

  List<Override> overrides({required List<ConnectivityResult> connectivity}) => <Override>[
    connectivityCheckProvider.overrideWith(
      (ref) => Stream<List<ConnectivityResult>>.value(connectivity),
    ),
    authStateProvider.overrideWith((ref) => Stream<User?>.value(null)),
    supabaseClientProvider.overrideWithValue(supabaseClient),
    storeWaitTimeProvider.overrideWith(_FakeStoreWaitTimeNotifier.new),
  ];

  group('Mobile Order & Pay タブ - 未認証状態', () {
    testWidgets('未ログイン用UIが表示されること', (tester) async {
      await pumpScreen(
        tester,
        const MobileOrderTabContainer(),
        overrides: overrides(connectivity: <ConnectivityResult>[ConnectivityResult.wifi]),
      );

      await waitUntil(
        tester,
        find.text('ご利用にはログインが必要です'),
        reason: 'connectivityCheckProvider と authStateProvider が未認証として解決するのを待つ',
      );

      expectVisible(tester, find.text('Mobile Order & Pay'), reason: 'ヘッダーが表示されるはず');
      expectVisible(tester, find.text('ご利用にはログインが必要です'), reason: '未認証なのでログインを促す文言が出るはず');
      // Pay 側のゲスト画面と文言が異なるので、Order のゲスト画面だと特定できる
      expectVisible(tester, find.textContaining('Starがたまります'), reason: 'Order タブ固有の説明文が出るはず');
      expectVisible(tester, find.text('ご利用ガイド'), reason: '未認証時はご利用ガイドへの導線が必要');
      expectVisible(tester, find.text('ログイン'), reason: '未認証時はログインFABが必要');
      expectVisible(tester, find.text('新規会員登録'), reason: '未認証時は新規会員登録FABが必要');
    });

    testWidgets('オフラインなら通信エラーの案内が表示されること', (tester) async {
      await pumpScreen(
        tester,
        const MobileOrderTabContainer(),
        overrides: overrides(connectivity: <ConnectivityResult>[ConnectivityResult.none]),
      );

      await waitUntil(
        tester,
        find.text('通信エラーが発生しました。'),
        reason: 'connectivityCheckProvider がオフラインとして解決するのを待つ',
      );

      expectVisible(
        tester,
        find.text('ご利用にはログインが必要です'),
        matcher: findsNothing,
        reason: 'オフライン時は認証状態の分岐まで進んではいけない',
      );
    });
  });
}
