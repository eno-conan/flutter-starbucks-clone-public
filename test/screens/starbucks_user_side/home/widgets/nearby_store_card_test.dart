import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:testingapp/core/models/store_mobile_order.dart';
import 'package:testingapp/provider/location_state_provider.dart';
import 'package:testingapp/provider/nearest_store_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/home/widgets/nearby_store_card.dart';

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

/// ホーム画面の「最寄り店舗」カード。
///
/// 期待する挙動: 現在地が取れていれば、最も近い店舗の名前・住所・距離を出す。
/// 現在地が無ければ案内文を出し、店舗の問い合わせはしない。どの状態でもタップで Stores タブへ移る。
void main() {
  Future<int> pumpCard(
    WidgetTester tester, {
    required LocationState location,
    Override? nearest,
  }) async {
    var openedCount = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          locationProvider.overrideWith(() => _FakeLocationNotifier(location)),
          // 現在地が無い状態で店舗を問い合わせたら、Supabase に届いて落ちる（問い合わせない確認を兼ねる）
          ?nearest,
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: NearbyStoreCard(onOpenStores: () => openedCount++)),
          ),
        ),
      ),
    );
    await tester.pump();
    return openedCount;
  }

  testWidgets('現在地が取れているとき、最寄りの店舗の名前・住所・距離を出すこと', (tester) async {
    await pumpCard(
      tester,
      location: LocationState(position: _position()),
      nearest: nearestStoreProvider.overrideWith(
        (ref) async => StoreMobileOrder(
          storeNumber: '0001',
          storeName: '錦糸町 丸井店',
          address: '東京都墨田区江東橋3-9-10',
          distance: 0.85,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('NEARBY STORES'), findsOneWidget);
    expect(find.text('錦糸町 丸井店'), findsOneWidget);
    expect(find.textContaining('東京都墨田区江東橋3-9-10'), findsOneWidget);
    expect(find.textContaining('850m'), findsOneWidget);
  });

  testWidgets('1km 以上は小数 1 桁の km で出すこと', (tester) async {
    await pumpCard(
      tester,
      location: LocationState(position: _position()),
      nearest: nearestStoreProvider.overrideWith(
        (ref) async => StoreMobileOrder(storeNumber: '0001', storeName: '遠い店', distance: 1.234),
      ),
    );
    await tester.pump();

    expect(find.textContaining('1.2km'), findsOneWidget);
  });

  testWidgets('店舗の取得中は、探している旨を出すこと', (tester) async {
    await pumpCard(
      tester,
      location: LocationState(position: _position()),
      nearest: nearestStoreProvider.overrideWith(
        // 完了しない Future（タイマーを使わないので、テスト終了時に未完了のタイマーが残らない）
        (ref) => Completer<StoreMobileOrder?>().future,
      ),
    );

    expect(find.text('最寄りの店舗を探しています'), findsOneWidget);
  });

  testWidgets('近くに店舗がないときは、見つからない旨を出すこと', (tester) async {
    await pumpCard(
      tester,
      location: LocationState(position: _position()),
      nearest: nearestStoreProvider.overrideWith((ref) async => null),
    );
    await tester.pump();

    expect(find.text('近くの店舗が見つかりません'), findsOneWidget);
  });

  testWidgets('店舗の取得に失敗したときは、取得できなかった旨を出すこと', (tester) async {
    await pumpCard(
      tester,
      location: LocationState(position: _position()),
      nearest: nearestStoreProvider.overrideWith((ref) async => throw Exception('network')),
    );
    await tester.pump();

    expect(find.text('最寄りの店舗を取得できませんでした'), findsOneWidget);
  });

  testWidgets('現在地が取れていないときは、位置情報をオンにする案内を出すこと', (tester) async {
    await pumpCard(tester, location: LocationState(error: '位置情報の権限が拒否されました。'));

    expect(find.text('位置情報をオンにすると最寄り店舗を表示します'), findsOneWidget);
  });

  testWidgets('現在地を取得中は、探している旨を出すこと', (tester) async {
    await pumpCard(tester, location: LocationState(isLoading: true));

    expect(find.text('最寄りの店舗を探しています'), findsOneWidget);
  });

  testWidgets('ボタンとカードのどちらをタップしても Stores タブへ移る処理が呼ばれること', (tester) async {
    var openedCount = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [locationProvider.overrideWith(() => _FakeLocationNotifier(LocationState()))],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: NearbyStoreCard(onOpenStores: () => openedCount++)),
          ),
        ),
      ),
    );

    await tester.tap(find.text('店舗を探す'));
    expect(openedCount, 1);

    await tester.tap(find.text('位置情報をオンにすると最寄り店舗を表示します'));
    expect(openedCount, 2);
  });
}
