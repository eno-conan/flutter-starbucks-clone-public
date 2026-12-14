import '../../../core/models/product.dart';
import '../../../core/services/data_loading_performance_helper.dart';
import '../../../data/repository/product.dart';

/// 商品一覧の取得を、画面から使える形にする。
///
/// [ProductRepository] の薄い包み。画面が `data/` と Firebase Performance を直接使わないために置く。
class ProductCatalogService {
  ProductCatalogService(this._repository);

  final ProductRepository _repository;

  /// カテゴリ別の商品を取得する（読み込みの時間を計測する）。失敗したら例外を投げる。
  Future<Map<String, List<Product>>> getProductsByCategory() {
    return DataLoadingPerformanceHelper.measureDataLoadWithErrorHandling(
      'products_data_load',
      _repository.getProductsByCategory,
      // 失敗は画面が扱う。計測にはエラーとして記録される
      (error, stackTrace) => Error.throwWithStackTrace(error, stackTrace),
      cacheInfo: const CacheInfo(usedCache: false, cacheType: 'repository'),
      dataInfo: const DataInfo(itemCount: 0, dataType: 'products', source: 'repository'),
    );
  }
}
