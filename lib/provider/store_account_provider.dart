import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/logger_service.dart';
import 'repository_providers.dart';

/// ユーザーが店舗アカウント（`store_profiles` に紐づく）かどうか。
///
/// メールアドレスの形（店舗番号の接頭辞など）には依存しない。
/// 店舗を増やすときは、アカウントと `store_profiles` の行を足すだけでよい。
/// 判定に失敗したときは、利用者側として扱う（これまでの通常ユーザーの経路を変えない）。
final isStoreAccountProvider = FutureProvider.autoDispose.family<bool, String>((ref, userId) async {
  try {
    final storeNumber = await ref.watch(storeOrderRepositoryProvider).getMyStoreNumber(userId);
    return storeNumber != null;
  } catch (error) {
    LoggerService.warn('店舗アカウントの判定に失敗しました。利用者側として扱います', error);
    return false;
  }
});
