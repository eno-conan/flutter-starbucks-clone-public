import '../../../core/models/store_mobile_order.dart';
import '../../../data/repository/store.dart';

/// 店舗の取得とお気に入りの更新を、画面から使える形にする。
///
/// [StoreRepository] の薄い包み。画面が `data/` を直接 import しないために置く。
class StoreService {
  StoreService(this._repository);

  final StoreRepository _repository;

  /// 現在地の近くの店舗を取得する。
  Future<List<StoreMobileOrder>> getNearbyStores(double latitude, double longitude) =>
      _repository.getNearbyStores(latitude, longitude);

  /// お気に入りの店舗番号を取得する。
  Future<List<String>> getFavoriteStoreNumbers() => _repository.getFavoriteStoreNumbers();

  /// お気に入りに追加する。
  Future<void> addFavoriteStore(String storeNumber) => _repository.addFavoriteStore(storeNumber);

  /// お気に入りから外す。
  Future<void> removeFavoriteStore(String storeNumber) =>
      _repository.removeFavoriteStore(storeNumber);
}
