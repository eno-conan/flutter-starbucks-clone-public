import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/store_mobile_order.dart';
import 'location_state_provider.dart';
import 'service_providers.dart';

/// 現在地から最も近い店舗（ホーム画面の「最寄り店舗」カード用）
///
/// - 現在地が取れていないときは `null`（位置情報の許可や取得の状態は [locationProvider] が持つ）
/// - 半径内（`CloseDistanceStoreService` の検索範囲）に店舗がなければ `null`
/// - 取得に失敗したときは `AsyncError`。ホームを開くたびに再試行して負荷をかけないよう、自動再試行はしない
final nearestStoreProvider = FutureProvider<StoreMobileOrder?>((ref) async {
  final position = ref.watch(locationProvider.select((state) => state.position));
  if (position == null) {
    return null;
  }
  final stores = await ref
      .read(closeDistanceStoreServiceProvider)
      .getCloseDistanceStoreStores(position.latitude, position.longitude);
  return stores.isEmpty ? null : stores.first;
}, retry: (retryCount, error) => null);
