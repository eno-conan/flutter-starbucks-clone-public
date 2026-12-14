import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

import '../../../../../helpers/tier1_screen.dart';

/// 期待する挙動（Issue #1345）:
/// - 現在地が取れる前に開いても、取れたあとに近くの店舗が表示される
/// - 現在地が取れない（許可の拒否・取得失敗）ときは、読み込み中のままにせず、理由を表示する
class _MockStoreService extends Mock implements StoreService {}

class _MockStoreRepository extends Mock implements StoreRepository {}

/// 現在地の状態をテストから変えられる Notifier（実際の位置情報の取得は行わない）。
class _FakeLocationNotifier extends LocationNotifier {
  _FakeLocationNotifier([LocationState? initial])
    : _initial = initial ?? LocationState(isLoading: true);

  final LocationState _initial;

  @override
  LocationState build() => _initial;

  LocationState get current => state;

  set current(LocationState next) => state = next;
}

Position _position() => Position(
  latitude: 35.0,
  longitude: 139.0,
  timestamp: DateTime(2026, 11, 28),
  accuracy: 1,
  altitude: 0,
  altitudeAccuracy: 1,
  heading: 0,
  headingAccuracy: 1,
  speed: 0,
  speedAccuracy: 1,
);

void main() {
  late _MockStoreService repository;

  setUp(() {
    repository = _MockStoreService();
    when(() => repository.getFavoriteStoreNumbers()).thenAnswer((_) async => <String>[]);
    when(
      () => repository.getNearbyStores(any(), any()),
    ).thenAnswer((_) async => [StoreMobileOrder(storeNumber: '0001', storeName: '近くのテスト店')]);
  });

  Future<_FakeLocationNotifier> pumpTab(WidgetTester tester, {LocationState? initial}) async {
    await pumpScreen(
      tester,
      const StoreSelectTabCloseDistanceStore(),
      overrides: [
        storeServiceProvider.overrideWithValue(repository),
        // 店舗選択ボタンが読む（この画面の読み込みは Service を通る）
        storeRepositoryProvider.overrideWithValue(_MockStoreRepository()),
        locationProvider.overrideWith(() => _FakeLocationNotifier(initial)),
      ],
    );
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(StoreSelectTabCloseDistanceStore)),
    );
    return container.read(locationProvider.notifier) as _FakeLocationNotifier;
  }

  group('StoreSelectTabCloseDistanceStore', () {
    testWidgets('現在地が取れる前に開いても、取れたあとに近くの店舗が表示されること', (tester) async {
      // Arrange: 現在地が未取得の状態でタブを開く
      final location = await pumpTab(tester);
      expect(find.byType(CircularProgressIndicator), findsOneWidget, reason: '現在地を待つあいだは読み込み中');
      verifyNever(() => repository.getNearbyStores(any(), any()));

      // Act: あとから現在地が取れる
      location.current = LocationState(position: _position());
      await tester.pump();
      await tester.pump();

      // Assert
      verify(() => repository.getNearbyStores(35.0, 139.0)).called(1);
      expect(find.text('近くのテスト店'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('現在地が取れなかったときは、読み込み中のままにせず理由を表示すること', (tester) async {
      // Arrange
      final location = await pumpTab(tester);

      // Act: 許可が拒否される
      location.current = LocationState(error: '位置情報の権限が拒否されました。');
      await tester.pump();
      await tester.pump();

      // Assert
      expect(find.text('位置情報の権限が拒否されました。'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      verifyNever(() => repository.getNearbyStores(any(), any()));
    });

    testWidgets('開いた時点で現在地が取れているときは、そのまま近くの店舗が表示されること', (tester) async {
      // Arrange
      await pumpTab(tester, initial: LocationState(position: _position()));

      // Act
      await tester.pump();
      await tester.pump();

      // Assert
      expect(find.text('近くのテスト店'), findsOneWidget);
    });
  });
}
