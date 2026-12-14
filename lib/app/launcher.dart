import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/services/logger_service.dart';
import '../provider/auth_state_provider.dart';
import '../provider/service_providers.dart';
import '../provider/store_account_provider.dart';
import '../provider/store_admin_provider.dart';
import '../screens/starbucks_store_side/mobileorder/orders.dart';
import '../screens/starbucks_user_side/home/main.dart';
import '../shared/widgets/splash_screen.dart';
import 'launcher_items.dart';
import 'launcher_layout.dart';

///ランチャー画面
class LauncherPage extends StatelessWidget {
  const LauncherPage({super.key, this.showSnackBar, this.stayOnLauncher = false});
  static String routeName = '/';

  /// `extra` に入れて、ログイン済みの一般ユーザーでも、ホームへ進まずランチャー画面に留める指定。
  ///
  /// 利用者側のホームから戻る操作でランチャー画面へ来たときに使う。指定が無い遷移
  /// （起動時など）は、これまでどおり、ログイン済みの一般ユーザーをホームへ進める。
  static const String stayOnLauncherExtraKey = 'stayOnLauncher';

  final bool? showSnackBar;

  /// ログイン済みの一般ユーザーを、ホームへ進めずランチャー画面に留めるか。
  final bool stayOnLauncher;

  @override
  Widget build(BuildContext context) {
    if (showSnackBar ?? false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('サインインしました。'), duration: Duration(seconds: 3)));
      });
    }
    return LauncherGate(stayOnLauncher: stayOnLauncher);
  }
}

/// 認証状態を見て、ランチャー画面（`/`）に何を出すかを振り分ける入口。
///
/// 取得中はスプラッシュ画面、未ログインとエラーは全項目の [LauncherScreen]、
/// ログイン済みは [_LoggedInDestination] に任せる。
class LauncherGate extends ConsumerWidget {
  const LauncherGate({super.key, this.stayOnLauncher = false});

  /// ログイン済みの一般ユーザーを、ホームへ進めずランチャー画面に留めるか（[LauncherPage.stayOnLauncher]）。
  final bool stayOnLauncher;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // デバイスの幅を取得
    final deviceWidth = MediaQuery.sizeOf(context).width;
    if (kDebugMode) {
      LoggerService.info('デバイス幅: $deviceWidth');
    }

    // 初回起動時は initialAuthStateProvider を使用
    final initialAuthAsync = ref.watch(initialAuthStateProvider);

    return initialAuthAsync.when(
      loading: () => const SplashScreen(),
      error: (error, _) {
        // 認証状態を取得できないときは、未ログインとして、全項目のランチャー画面を出す
        LoggerService.warn('ランチャー画面の表示時に、認証状態の取得でエラーが発生しました', error);
        return const LauncherScreen();
      },
      data: (user) {
        if (user == null) {
          return const LauncherScreen();
        }
        return _LoggedInDestination(
          userId: user.id,
          isAdminUser: isStoreAdminUser(user),
          stayOnLauncher: stayOnLauncher,
        );
      },
    );
  }
}

/// ログイン済みユーザーの行き先を決める。
///
/// 店舗アカウント（`store_profiles` に紐づく）は、ランチャー画面に留める。
/// 店舗側の画面から戻る操作で、利用者側のホームへ飛ばさないため。
/// 管理者（`app_metadata.role = 'store_admin'`）も同じく、ランチャー画面に留め、店舗側の項目だけを出す。
/// それ以外は、ホームへ進む。ただし [stayOnLauncher] のときは、ランチャー画面（すべての項目）に留める。
class _LoggedInDestination extends ConsumerWidget {
  const _LoggedInDestination({
    required this.userId,
    required this.isAdminUser,
    required this.stayOnLauncher,
  });
  final String userId;

  /// 一般ユーザーを、ホームへ進めずランチャー画面に留めるか
  final bool stayOnLauncher;

  /// 起動時に取得したユーザーが管理者か（認証状態の Stream が届く前でも判定できる）
  final bool isAdminUser;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 管理者は、店舗かどうかの判定（通信）を待たずに、店舗側の項目を出す
    if (isAdminUser || ref.watch(isStoreAdminProvider)) {
      return LauncherScreen(items: storeSideLauncherItems);
    }
    final isStoreAccount = ref.watch(isStoreAccountProvider(userId));
    return isStoreAccount.when(
      loading: () => const SplashScreen(),
      error: (error, _) => stayOnLauncher ? const LauncherScreen() : const _RedirectToHome(),
      // 店舗アカウントには、店舗側の項目だけを出す（利用者側へは入れない）
      data: (isStore) {
        if (isStore) {
          return LauncherScreen(items: storeSideLauncherItems);
        }
        return stayOnLauncher ? const LauncherScreen() : const _RedirectToHome();
      },
    );
  }
}

/// 描画後にホームへ移動する（描画中は初期化中の画面を出す）。
class _RedirectToHome extends StatelessWidget {
  const _RedirectToHome();

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) {
        context.go(Home.routeName);
      }
    });
    return const SplashScreen();
  }
}

/// 未ログイン時のコンテンツ（店舗アカウントのランチャー画面にも使う）
class LauncherScreen extends ConsumerWidget {
  const LauncherScreen({super.key, this.items});

  /// 表示する項目。null のときは、すべての項目（[launcherItems]）を出す。
  final List<LauncherItem>? items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Starbucks and ...', style: TextStyle(color: Colors.white)),
        key: ValueKey('launcher_page_app_bar'),
      ),
      body: Column(
        key: ValueKey('launcher_page_body'),
        children: [
          // 🆕 Crashlyticsテストセクション（デバッグモードのみ表示）
          if (kDebugMode) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10, horizontal: 15),
              child: _CrashlyticsTestSection(),
            ),
          ],
          Expanded(
            child: LauncherLayout(
              items: items ?? launcherItems,
              onSelect: (item) => _openLauncherItem(context, ref, item),
            ),
          ),
        ],
      ),
    );
  }
}

/// 選ばれた項目の行き先へ進む。
void _openLauncherItem(BuildContext context, WidgetRef ref, LauncherItem item) {
  final routeName = item.routeName;
  // 未ログインで「店舗」を選んだときは、注文一覧（「ログイン」ボタンだけの画面）を挟まず、
  // ログイン画面へ進む。push なので、ログイン画面で戻ると、ランチャー画面に戻る
  // （会員側と店舗側の操作を続けて行うため）。ログイン済みは、これまでどおり注文一覧へ。
  final isStoreEntry = routeName == StoreSideOrderList.routeName;
  if (isStoreEntry && ref.read(authServiceProvider).checkUserLoginStatus() == null) {
    context.push<void>(ButtonLogin.loginLocation);
    return;
  }
  context.go(routeName);
}

/// 🆕 Firebase Crashlyticsのテスト機能セクション
class _CrashlyticsTestSection extends StatelessWidget {
  const _CrashlyticsTestSection();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const .all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.orange.shade300),
        borderRadius: BorderRadius.circular(8),
        color: Colors.orange.shade50,
      ),
      child: Column(
        spacing: 12,
        children: [
          Text(
            '🔥 Crashlytics テスト（デバッグのみ）',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.orange),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              // ユーザー情報とログを設定
              await FirebaseCrashlytics.instance.setUserIdentifier('test_user_menu_page');
              await FirebaseCrashlytics.instance.setCustomKey('test_location', 'menu_page');
              await FirebaseCrashlytics.instance.setCustomKey('app_version', '1.0.0');
              await FirebaseCrashlytics.instance.log(
                'Testing crash from LauncherPage with user info',
              );

              // 強制的なクラッシュを実行（注意：アプリが終了します）
              FirebaseCrashlytics.instance.crash();
            },
            icon: const Icon(Icons.dangerous, size: 18),
            label: const Text('クラッシュテスト'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
          ),
        ],
      ),
    );
  }
}
