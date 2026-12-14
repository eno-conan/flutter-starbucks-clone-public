// ダミーデータを提供するサービスクラス
import 'package:sqflite/sqflite.dart';

import '../../../core/models/store_mobile_order.dart';
import '../../../shared/helpers/local_database.dart';
import 'store_cache_service.dart';

// お気に入り店舗サービスクラス
class FavoriteStoreService {
  final dbHelper = DatabaseHelper.instance;

  // お気に入り店舗番号のリストを取得
  Future<List<String>> getFavoriteStoreNumbers() async {
    final db = await dbHelper.database;

    final result = await db.query('favorite_stores', orderBy: 'created_at DESC');

    if (result.isEmpty) {
      return [];
    }

    // 店舗番号のみを取得
    return result.map((item) => item['store_number']! as String).toList();
  }

  // お気に入り店舗の詳細情報を取得（キャッシュサービスと連携）
  Future<List<StoreMobileOrder>> getFavoriteStores(StoreCacheService cacheService) async {
    final favoriteStoreNumbers = await getFavoriteStoreNumbers();

    if (favoriteStoreNumbers.isEmpty) {
      return [];
    }

    // 全店舗データを取得
    final allStores = await cacheService.getData('stores');

    // お気に入りの店舗だけをフィルタリング（Set使用でO(1)検索に最適化）
    final favoriteStoreNumbersSet = favoriteStoreNumbers.toSet();
    final favoriteStoresData = allStores.where((store) {
      final storeNumber = store['store_number']?.toString() ?? '';
      return favoriteStoreNumbersSet.contains(storeNumber);
    }).toList();

    // Map<String, dynamic>からStoreMobileOrderオブジェクトに変換
    return favoriteStoresData.map((json) => StoreMobileOrder.fromJson(json)).toList();
  }

  // 店舗がお気に入りに登録されているか確認
  Future<bool> isStoreFavorite(String storeNumber) async {
    final db = await dbHelper.database;

    final result = await db.query(
      'favorite_stores',
      where: 'store_number = ?',
      whereArgs: [storeNumber],
    );

    return result.isNotEmpty;
  }

  // お気に入り店舗を追加
  Future<void> addFavoriteStore(String storeNumber) async {
    final db = await dbHelper.database;

    final timestamp = DateTime.now().millisecondsSinceEpoch;

    await db.insert('favorite_stores', {
      'store_number': storeNumber,
      'created_at': timestamp,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // お気に入り店舗を削除
  Future<void> removeFavoriteStore(String storeNumber) async {
    final db = await dbHelper.database;

    await db.delete('favorite_stores', where: 'store_number = ?', whereArgs: [storeNumber]);
  }

  // すべてのお気に入り店舗を削除
  Future<void> clearAllFavorites() async {
    final db = await dbHelper.database;
    await db.delete('favorite_stores');
  }
}
