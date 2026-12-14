import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'repository_providers.dart';
import 'service_providers.dart';

/// カート内の商品の合計点数。
///
/// 画面を開くたびに取得し直す（autoDispose）。1 回の注文の上限（`maxOrderItemCount`）の
/// 判定に使う。
final cartItemCountProvider = FutureProvider.autoDispose<int>((ref) {
  final userId = ref.watch(authServiceProvider).getUserId();
  return ref.watch(cartRepositoryProvider).getTotalItemCount(userId);
});
