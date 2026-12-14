import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/store_mobile_order.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/connectivity_check_provider.dart';
import 'package:testingapp/provider/location_state_provider.dart';
import 'package:testingapp/provider/nearest_store_provider.dart';
import 'package:testingapp/provider/supabase_client_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/home/main.dart';

import '../../../helpers/tier1_screen.dart';

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

class _FakeLocationNotifier extends LocationNotifier {
  @override
  LocationState build() => LocationState();
}

/// ホーム画面の案内カード（入れ替え後）。
///
/// 期待する挙動: 仮置きの「カスタマイズ無料チケット」「ドリンク無料チケット」は出ない。
/// オンラインストア・eGift・デジタルカードギフト・2 段階認証・最寄り店舗の順でカードが並ぶ。
/// 2 段階認証の「設定する」をタップすると、メンテナンス中のダイアログが出る。
/// オフラインのときは、最寄り店舗のカードだけ出さない。
void main() {
  Future<void> pumpHome(
    WidgetTester tester, {
    ConnectivityResult connectivity = ConnectivityResult.wifi,
  }) async {
    final goTrue = _MockGoTrueClient();
    when(() => goTrue.onAuthStateChange).thenAnswer((_) => const Stream<AuthState>.empty());
    final supabase = _MockSupabaseClient();
    when(() => supabase.auth).thenReturn(goTrue);

    final overrides = <Override>[
      supabaseClientProvider.overrideWithValue(supabase),
      connectivityCheckProvider.overrideWith(
        (ref) => Stream<List<ConnectivityResult>>.value(<ConnectivityResult>[connectivity]),
      ),
      initialAuthStateProvider.overrideWith((ref) async => null),
      authStateProvider.overrideWith((ref) => Stream<User?>.value(null)),
      locationProvider.overrideWith(_FakeLocationNotifier.new),
      nearestStoreProvider.overrideWith((ref) async => null as StoreMobileOrder?),
    ];
    // 全カードを一度に描画できるよう、縦に長い画面にする（リストは見えている範囲だけ作られる）。
    // テストの既定フォントは幅が広いので、横も広げる
    await pumpScreen(tester, const Home(), overrides: overrides, size: const Size(800, 5000));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('仮置きの無料チケットのカードが出ないこと', (tester) async {
    await pumpHome(tester);

    expect(find.text('カスタマイズ無料チケット'), findsNothing);
    expect(find.text('ドリンク無料チケット'), findsNothing);
  });

  testWidgets('案内カードが仕様の順に並ぶこと', (tester) async {
    await pumpHome(tester);

    final labels = <String>[
      'Online Store Lineup',
      'STARBUCKS EGIFT',
      'DIGITAL STARBUCKS CARD GIFT',
      'セキュリティ強化のため\n設定をお願いします',
      'NEARBY STORES',
    ];
    final tops = <double>[for (final label in labels) tester.getTopLeft(find.text(label)).dy];
    final sorted = <double>[...tops]..sort();
    expect(tops, sorted, reason: 'カードは $labels の順に上から並ぶ');
    expect(find.text('eGiftを贈る'), findsOneWidget);
    expect(find.text('Digital Cardを贈る'), findsOneWidget);
  });

  testWidgets('2 段階認証の「設定する」をタップすると、メンテナンス中のダイアログが出ること', (tester) async {
    await pumpHome(tester);

    await tester.tap(find.text('設定する'));
    await tester.pumpAndSettle();

    expect(find.text('ただいまメンテナンス中です'), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('ただいまメンテナンス中です'), findsNothing);
  });

  testWidgets('オフラインのときは、最寄り店舗のカードだけ出さないこと', (tester) async {
    await pumpHome(tester, connectivity: ConnectivityResult.none);

    expect(find.text('NEARBY STORES'), findsNothing);
    expect(find.text('Online Store Lineup'), findsOneWidget);
  });
}
