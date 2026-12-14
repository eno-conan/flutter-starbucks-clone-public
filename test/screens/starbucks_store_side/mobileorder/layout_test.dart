import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/constants/provided_status.dart';
import 'package:testingapp/core/models/store_order.dart';
import 'package:testingapp/data/repository/store_order_repository.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/order_detail.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/orders.dart';
import 'package:testingapp/services/auth_service.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

// 店舗側の注文一覧・注文詳細のはみ出しを確かめる（#1400）。

class _MockAuthService extends Mock implements AuthService {}

class _MockStoreOrderRepository extends Mock implements StoreOrderRepository {}

const String _userId = 'store-user-1';

const User _storeUser = User(
  id: _userId,
  appMetadata: <String, dynamic>{},
  userMetadata: <String, dynamic>{},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
  email: 'store-user-1@example.com',
);

StoreOrder _order() => StoreOrder(
  orderId: 'order-1',
  storeNumber: '0011',
  storeName: 'スターバックス コーヒー 東京ミッドタウン日比谷店',
  providedStatus: ProvidedStatus.pending,
  usage: 2,
  pickupNumber: 'A123',
  createdAt: DateTime(2026, 11, 1, 9, 5),
  items: <StoreOrderItem>[
    StoreOrderItem(
      detailId: 'd1',
      productName: 'ダーク モカ チップ クリーム フラペチーノ',
      temperatureType: 'ICE',
      sizeName: 'Venti',
      count: 12,
    ),
    StoreOrderItem(
      detailId: 'd2',
      productName: 'ドリップ コーヒー',
      temperatureType: 'HOT',
      sizeName: 'Tall',
      count: 1,
    ),
  ],
);

void main() {
  testLayoutMatrix('店舗側の注文一覧（注文が 1 件）', (tester, size) async {
    final authService = _MockAuthService();
    final repository = _MockStoreOrderRepository();
    when(() => authService.checkUserLoginStatus()).thenReturn(_userId);
    when(() => repository.getMyStoreNumber(any())).thenAnswer((_) async => '0011');
    when(() => repository.getStoreOrders(any())).thenAnswer((_) async => <StoreOrder>[_order()]);

    await pumpScreen(
      tester,
      const StoreSideOrderList(),
      size: size,
      overrides: <Override>[
        authServiceProvider.overrideWithValue(authService),
        storeOrderRepositoryProvider.overrideWithValue(repository),
        authStateProvider.overrideWith((ref) => Stream<User?>.value(_storeUser)),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('A123'), findsWidgets);
  });

  testLayoutMatrix('店舗側の注文詳細（商品名・店舗名が長い）', (tester, size) async {
    await pumpScreen(
      tester,
      StoreSideOrderDetail(order: _order()),
      size: size,
      overrides: <Override>[
        storeOrderRepositoryProvider.overrideWithValue(_MockStoreOrderRepository()),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('A123'), findsWidgets);
  });
}
