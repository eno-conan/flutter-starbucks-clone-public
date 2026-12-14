import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../constants/route_paths.dart';
import '../../provider/auth_state_provider.dart';
import '../../provider/store_account_provider.dart';
import '../../provider/store_admin_provider.dart';
import 'splash_screen.dart';

/// 店舗アカウントと管理者を、利用者側の画面へ入れないようにする見張り。
///
/// 利用者側の画面（ボトムナビのシェル）を包む。ログイン中のユーザーが店舗アカウント
/// （`store_profiles` に紐づく）か管理者（`app_metadata.role == 'store_admin'`）なら、
/// 店舗側の注文一覧へ移す。管理者は判定を待たずに移す。
///
/// - 店舗かどうかの判定が終わるまでは、[child] をそのまま出す（利用者側の起動を遅らせない）。
/// - 判定に失敗したときは、利用者側として扱う（`isStoreAccountProvider` の既定）。
/// - 未ログインは、そのまま通す。
class StoreAccountGuard extends ConsumerWidget {
  const StoreAccountGuard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(authStateProvider.select((auth) => auth.value?.id));
    // 管理者は、店舗かどうかの判定（通信）を待たずに先に判定する
    final isAdmin = ref.watch(isStoreAdminProvider);
    final isStoreAccount =
        isAdmin || (userId != null && (ref.watch(isStoreAccountProvider(userId)).value ?? false));

    if (isStoreAccount) {
      return const _RedirectToStoreSide();
    }
    return child;
  }
}

/// 描画後に、店舗側の注文一覧へ移動する（描画中は初期化中の画面を出す）。
class _RedirectToStoreSide extends StatelessWidget {
  const _RedirectToStoreSide();

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) {
        context.go(RoutePaths.storeSideOrderList);
      }
    });
    return const SplashScreen();
  }
}
