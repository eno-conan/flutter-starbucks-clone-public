import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/core/models/store_mobile_order.dart';
import 'package:testingapp/data/repository/store.dart';
import 'package:testingapp/provider/location_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/store/tab_close_distance_store/tab_close_distance_store.dart';
import 'package:testingapp/services/mobile_order_pay/store/store_service.dart';

import '../../../../../helpers/layout_matrix.dart';
import '../../../../../helpers/tier1_screen.dart';

// 店舗選択の「近くの店舗」タブのはみ出しを確かめる（#1406）。
//
// 期待する挙動: 長い店舗名・住所でも、店舗の行（名前・お気に入り・受取時間・ボタン）がはみ出さない。
// 店舗選択の画面全体は、地図タブ（GoogleMap）を含み描画できないため、このタブだけを見る。

class _MockStoreService extends Mock implements StoreService {}

class _MockStoreRepository extends Mock implements StoreRepository {}

class _FixedLocationNotifier extends LocationNotifier {
  @override
  LocationState build() => LocationState(
    position: Position(
      latitude: 35.0,
      longitude: 139.0,
      timestamp: DateTime(2026, 12, 12),
      accuracy: 1,
      altitude: 0,
      altitudeAccuracy: 1,
      heading: 0,
      headingAccuracy: 1,
      speed: 0,
      speedAccuracy: 1,
    ),
  );
}

void main() {
  testLayoutMatrix('店舗選択（近くの店舗タブ）', (tester, size) async {
    final service = _MockStoreService();
    when(() => service.getFavoriteStoreNumbers()).thenAnswer((_) async => <String>['0001']);
    when(() => service.getNearbyStores(any(), any())).thenAnswer(
      (_) async => [
        StoreMobileOrder(
          storeNumber: '0001',
          openingTime: const TimeOfDay(hour: 0, minute: 0),
          closingTime: const TimeOfDay(hour: 23, minute: 59),
          storeName: 'スターバックス コーヒー 東京ミッドタウン日比谷アネックス店',
          address: '東京都千代田区有楽町一丁目1番2号 東京ミッドタウン日比谷 6階',
        ),
        StoreMobileOrder(
          storeNumber: '0002',
          storeName: '近くのテスト店',
          openingTime: const TimeOfDay(hour: 0, minute: 0),
          closingTime: const TimeOfDay(hour: 23, minute: 59),
        ),
      ],
    );

    await pumpScreen(
      tester,
      const StoreSelectTabCloseDistanceStore(),
      size: size,
      overrides: [
        storeServiceProvider.overrideWithValue(service),
        // 店舗選択ボタンが読む（営業時間は店舗に入れてあるので、通信はしない）
        storeRepositoryProvider.overrideWithValue(_MockStoreRepository()),
        locationProvider.overrideWith(_FixedLocationNotifier.new),
      ],
    );
    await tester.pumpAndSettle();

    expect(find.text('近くのテスト店'), findsOneWidget, reason: '店舗が表示されていること');
  });
}
