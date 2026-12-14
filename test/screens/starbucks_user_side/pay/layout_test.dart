import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/connectivity_check_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/pay/pay_screen.dart';
import 'package:testingapp/screens/starbucks_user_side/pay/payment/deposit_screen.dart';
import 'package:testingapp/screens/starbucks_user_side/pay/setting/pay_setting_screen.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

// 支払い（Pay、入金、Pay 設定）のはみ出しを確かめる（#1400）。

List<Override> _overrides({required List<ConnectivityResult> connectivity, required User? user}) =>
    <Override>[
      connectivityCheckProvider.overrideWith(
        (ref) => Stream<List<ConnectivityResult>>.value(connectivity),
      ),
      authStateProvider.overrideWith((ref) => Stream<User?>.value(user)),
    ];

void main() {
  testLayoutMatrix('Pay 画面（未ログイン）', (tester, size) async {
    await pumpScreen(
      tester,
      const Pay(),
      size: size,
      overrides: _overrides(
        connectivity: <ConnectivityResult>[ConnectivityResult.wifi],
        user: null,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('ご利用にはログインが必要です'), findsOneWidget);
  });

  testLayoutMatrix('Pay 画面（オフライン）', (tester, size) async {
    await pumpScreen(
      tester,
      const Pay(),
      size: size,
      overrides: _overrides(
        connectivity: <ConnectivityResult>[ConnectivityResult.none],
        user: null,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('通信エラーが発生しました。'), findsOneWidget);
  });

  testLayoutMatrix('Pay 設定画面', (tester, size) async {
    await pumpScreen(tester, const PaySettingPage(), size: size);
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('入金画面', (tester, size) async {
    await pumpScreen(
      tester,
      const PayPayment(),
      size: size,
      overrides: _overrides(
        connectivity: <ConnectivityResult>[ConnectivityResult.wifi],
        user: null,
      ),
    );
    await tester.pump();
  });
}
