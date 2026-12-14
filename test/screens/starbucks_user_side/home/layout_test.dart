import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/store_mobile_order.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/connectivity_check_provider.dart';
import 'package:testingapp/provider/location_state_provider.dart';
import 'package:testingapp/provider/nearest_store_provider.dart';
import 'package:testingapp/provider/supabase_client_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/home/main.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

class _FakeLocationNotifier extends LocationNotifier {
  _FakeLocationNotifier(this._initial);
  final LocationState _initial;

  @override
  LocationState build() => _initial;
}

Position _position() => Position(
  longitude: 139.8147,
  latitude: 35.6969,
  timestamp: DateTime(2026, 12, 11),
  accuracy: 1,
  altitude: 0,
  altitudeAccuracy: 1,
  heading: 0,
  headingAccuracy: 1,
  speed: 0,
  speedAccuracy: 1,
);

/// ホーム画面の案内カードが、はみ出さないこと（#1397）。
///
/// 縦は固定せず（全カードを一度に描画するため）、画面幅 × 文字サイズで確かめる。
void main() {
  Future<void> pumpHome(
    WidgetTester tester,
    Size size, {
    required LocationState location,
    required Future<StoreMobileOrder?> Function() nearest,
  }) async {
    final goTrue = _MockGoTrueClient();
    when(() => goTrue.onAuthStateChange).thenAnswer((_) => const Stream<AuthState>.empty());
    final supabase = _MockSupabaseClient();
    when(() => supabase.auth).thenReturn(goTrue);

    await pumpScreen(
      tester,
      const Home(),
      // リストは見えている範囲だけ作られるので、全カードが入る高さにする
      size: Size(size.width, 5000),
      overrides: <Override>[
        supabaseClientProvider.overrideWithValue(supabase),
        connectivityCheckProvider.overrideWith(
          (ref) =>
              Stream<List<ConnectivityResult>>.value(<ConnectivityResult>[ConnectivityResult.wifi]),
        ),
        initialAuthStateProvider.overrideWith((ref) async => null),
        authStateProvider.overrideWith((ref) => Stream<User?>.value(null)),
        locationProvider.overrideWith(() => _FakeLocationNotifier(location)),
        nearestStoreProvider.overrideWith((ref) => nearest()),
      ],
    );
    await tester.pump();
    await tester.pump();
  }

  testLayoutMatrix('案内カード（店名・住所が長い最寄り店舗）', (tester, size) async {
    await pumpHome(
      tester,
      size,
      location: LocationState(position: _position()),
      nearest: () async => StoreMobileOrder(
        storeNumber: '0001',
        storeName: 'スターバックス コーヒー 錦糸町 テルミナ 駅前 ロードサイド 店',
        address: '東京都墨田区江東橋三丁目九番十号 丸井錦糸町店 ビル 二階',
        distance: 12.345,
      ),
    );

    expect(find.text('NEARBY STORES'), findsOneWidget);
    expect(find.text('Digital Cardを贈る'), findsOneWidget);
  });

  testLayoutMatrix('案内カード（位置情報が取れていない）', (tester, size) async {
    await pumpHome(
      tester,
      size,
      location: LocationState(error: '位置情報の権限が拒否されました。'),
      nearest: () async => null,
    );

    expect(find.text('位置情報をオンにすると最寄り店舗を表示します'), findsOneWidget);
  });

  testLayoutMatrix('2 段階認証のメンテナンス中ダイアログ', (tester, size) async {
    await pumpHome(tester, size, location: LocationState(), nearest: () async => null);

    await tester.tap(find.text('設定する'));
    await tester.pumpAndSettle();

    expect(find.text('ただいまメンテナンス中です'), findsOneWidget);
  });
}
