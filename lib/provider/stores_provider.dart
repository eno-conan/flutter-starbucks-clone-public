import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'repository_providers.dart';

// Notifier クラスに変更
class StoreNotifier extends Notifier<List<Map<String, dynamic>>> {
  @override
  List<Map<String, dynamic>> build() {
    // 初期状態を返す
    return [];
  }

  // Repository からデータを取得して保存する
  Future<void> fetchStores() async {
    final response = await ref.read(storeRepositoryProvider).getAllStores();
    state = response;
  }
}

// NotifierProvider を作成
final storeProvider = NotifierProvider<StoreNotifier, List<Map<String, dynamic>>>(
  StoreNotifier.new,
);
