import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_shell.dart';
import '../../app/launcher.dart';
import '../../core/models/mobile_order_completion.dart';
import '../../core/models/mobile_order_history.dart';
import '../../core/models/store_order.dart';
import '../../core/services/logger_service.dart';
import '../../screens/starbucks_store_side/mobileorder/order_detail.dart';
import '../../screens/starbucks_store_side/mobileorder/orders.dart';
import '../../screens/starbucks_store_side/setting/admin_mfa.dart';
import '../../screens/starbucks_store_side/setting/create_store_account.dart';
import '../../screens/starbucks_store_side/setting/main.dart';
import '../../screens/starbucks_user_side/e_ticket/e_ticket_use_in_store.dart';
import '../../screens/starbucks_user_side/e_ticket/main.dart';
import '../../screens/starbucks_user_side/gift/gift_screen.dart';
import '../../screens/starbucks_user_side/gift/gift_starbucks_egift/egift_creation_screen.dart';
import '../../screens/starbucks_user_side/home/main.dart';
import '../../screens/starbucks_user_side/inbox/main.dart';
import '../../screens/starbucks_user_side/map/main.dart';
import '../../screens/starbucks_user_side/mobile_order_pay/mobileorder_tab_container.dart';
import '../../screens/starbucks_user_side/mobile_order_pay/order_success_screen.dart';
import '../../screens/starbucks_user_side/mobile_order_pay/store/store_selection.dart';
import '../../screens/starbucks_user_side/mobile_order_pay/tab_histories/histories_detail.dart';
import '../../screens/starbucks_user_side/mobile_order_pay/tab_order/conversational_order.dart';
import '../../screens/starbucks_user_side/mobile_order_pay/tab_order/pickup_method.dart';
import '../../screens/starbucks_user_side/mobile_order_pay/tab_order/product_selected.dart';
import '../../screens/starbucks_user_side/mobile_order_pay/tab_order/products.dart';
import '../../screens/starbucks_user_side/pay/pay_screen.dart';
import '../../screens/starbucks_user_side/pay/payment/deposit_screen.dart';
import '../../screens/starbucks_user_side/pay/setting/pay_setting_screen.dart';
import '../../screens/starbucks_user_side/rewards/components/member_status_screen.dart';
import '../../screens/starbucks_user_side/rewards/history/star_history_screen.dart';
import '../../screens/starbucks_user_side/rewards/rewards_screen.dart';
import '../../screens/starbucks_user_side/setting/main.dart';
import '../../screens/starbucks_user_side/setting/passkey_setting/main.dart';
import '../../screens/starbucks_user_side/setting/switch_notify_setting/main.dart';
import '../../screens/starbucks_user_side/star_reward_exchange/main.dart';
import '../../shared/widgets/error_screen.dart';
import '../../shared/widgets/splash_screen.dart';
import '../../shared/widgets/store_account_guard.dart';
import '../../shared/widgets/under_development_screen.dart';
import '../../utils/sanitization_utils.dart';

/// メイン画面・その他のルート定義
final class MainRoutes {
  /// `extra` が無い・型が違うときの画面（リンクでの直接遷移など、`extra` を渡せない経路向け）
  static Widget _invalidExtraScreen(BuildContext context, GoRouterState state) {
    LoggerService.warn('遷移に必要な extra がありません: ${state.uri.path}');
    return ErrorScreen(
      error: '画面を表示できませんでした',
      onBackToHome: () => context.go(LauncherPage.routeName),
    );
  }

  static List<RouteBase> get routes => [
    // 初期ルート（起動直後の初期化中に表示する）
    GoRoute(path: SplashScreen.routeName, builder: (context, state) => const SplashScreen()),
    // ランチャー画面
    GoRoute(
      path: LauncherPage.routeName,
      builder: (context, state) {
        final extra = GoRouter.of(context).state.extra as Map<String, dynamic>? ?? {};
        final showSnackBar = extra['showSnackBar'] as bool? ?? false;
        final stayOnLauncher = extra[LauncherPage.stayOnLauncherExtraKey] as bool? ?? false;
        return LauncherPage(showSnackBar: showSnackBar, stayOnLauncher: stayOnLauncher);
      },
      // routes: AppRouter.routeList,
    ),
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) {
        // 店舗アカウントは、利用者側（この 5 タブ）へ入れず、店舗側の注文一覧へ移す
        return StoreAccountGuard(child: ScaffoldWithCustomNavBar(navigationShell: navigationShell));
      },
      branches: [
        // ホームタブ
        StatefulShellBranch(
          routes: [GoRoute(path: Home.routeName, builder: (context, state) => Home())],
        ),
        // 支払タブ
        StatefulShellBranch(
          routes: [GoRoute(path: Pay.routeName, builder: (context, state) => Pay())],
        ),
        // 店舗タブ
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: Store.routeName,
              builder: (context, state) {
                return const Store();
              },
            ),
          ],
        ),
        // モバイルオーダータブ
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: MobileOrderTabContainer.routeName,
              builder: (context, state) {
                final tabParam = SanitizationUtils.sanitizeQueryParameter(
                  state.uri.queryParameters['tab'] ?? '0',
                );
                final tabIndex = int.tryParse(tabParam) ?? 0;
                return MobileOrderTabContainer(initialTabIndex: tabIndex);
              },
              routes: [
                // 店舗選択
                GoRoute(
                  path: StoreSelect.routeName,
                  builder: (context, state) => const StoreSelect(),
                  // routes: [],
                ),
                // 受取方法選択
                GoRoute(
                  path: MobileOrderPickupMethod.routeName,
                  builder: (context, state) => const MobileOrderPickupMethod(),
                ),
                // 商品一覧
                GoRoute(
                  path: MobileOrderProducts.routeName,
                  builder: (context, state) => const MobileOrderProducts(),
                ),
                // 商品詳細
                GoRoute(
                  path: MobileOrderSelectedProduct.routeName,
                  builder: (context, state) => const MobileOrderSelectedProduct(),
                ),
                // チャット注文
                GoRoute(
                  path: MobileOrderConversationalOrder.routeName,
                  builder: (context, state) => const MobileOrderConversationalOrder(),
                ),
                GoRoute(
                  path: MobileOrderPayTabHistoriesHistoryDetail.routeName,
                  builder: (context, state) {
                    final extra = state.extra;
                    if (extra is! MobileOrderHistory) {
                      return _invalidExtraScreen(context, state);
                    }
                    return MobileOrderPayTabHistoriesHistoryDetail(orderHistory: extra);
                  },
                ),
              ],
            ),
          ],
        ),
        // Giftタブ
        StatefulShellBranch(
          routes: [GoRoute(path: Gift.routeName, builder: (context, state) => Gift())],
        ),
      ],
    ),
    // Home -> 設定画面
    //
    // 設定画面のサブ画面は子ルートとして定義する。
    // 以前はトップレベルに並べていたため、呼び出し側が実在しない
    // `/home/a/...` を組み立ててもマッチせず、errorBuilder 経由で
    // ランチャー画面が表示されるだけになっていた。
    // 子ルートにすることで URL が画面階層と一致し、
    // 呼び出し側は `${Setting.routeName}/${サブ画面.routeName}` で組み立てられる。
    GoRoute(
      path: Setting.routeName,
      builder: (context, state) {
        return const Setting();
      },
      routes: [
        // 設定画面 -> 通知設定
        GoRoute(
          path: SwitchNotifySetting.routeName,
          pageBuilder: (context, state) =>
              _buildPageWithAnimationFromBottomToTop(const SwitchNotifySetting()),
        ),
        // 設定画面 -> パスキー設定
        GoRoute(
          path: PasskeySetting.routeName,
          pageBuilder: (context, state) =>
              _buildPageWithAnimationFromBottomToTop(const PasskeySetting()),
        ),
      ],
    ),
    // ==========Home経由で表示==========
    // Home -> eチケット
    GoRoute(
      path: ETicket.routeName,
      builder: (context, state) {
        return const ETicket();
      },
    ),
    // Home -> Inbox
    GoRoute(
      path: InboxTopPage.routeName,
      builder: (context, state) {
        return const InboxTopPage();
      },
    ),
    // Home -> スターリワードに交換
    GoRoute(
      path: ExchangeStarReward.routeName,
      builder: (context, state) {
        return const ExchangeStarReward();
      },
    ),
    // eチケット店内利用画面
    GoRoute(
      path: ETicketUseInStore.routeName,
      pageBuilder: (context, state) {
        final rawTicketId = SanitizationUtils.sanitizeQueryParameter(
          state.uri.queryParameters[ETicketUseInStore.ticketIdQueryKey] ?? '',
        );
        return _buildPageWithAnimationFromRightToLeft(
          ETicketUseInStore(ticketId: ETicketUseInStore.parseTicketId(rawTicketId)),
        );
      },
    ), // Home -> スターリワード
    GoRoute(
      path: Rewards.routeName,
      pageBuilder: (context, state) => _buildPageWithAnimationFromRightToLeft(const Rewards()),
      routes: [
        // トップ -> スターリワード -> 会員ステータス
        GoRoute(
          path: StarRewardMemberStatus.routeName,
          pageBuilder: (context, state) =>
              _buildPageWithAnimationFromBottomToTop(const StarRewardMemberStatus()),
        ),
        // トップ -> スターリワード -> Star獲得・交換・失効履歴
        GoRoute(
          path: StarRewardExpirationDateRetainedStarsHistories.routeName,
          builder: (context, state) {
            return const StarRewardExpirationDateRetainedStarsHistories();
          },
        ),
      ],
    ),
    // 未実装機能の案内画面
    //
    // 未着手の UI から遷移させる。機能名は feature クエリパラメータで渡す。
    GoRoute(
      path: UnderDevelopment.routeName,
      pageBuilder: (context, state) {
        final featureName = SanitizationUtils.sanitizeQueryParameter(
          state.uri.queryParameters['feature'] ?? '',
        );
        return _buildPageWithAnimationFromRightToLeft(UnderDevelopment(featureName: featureName));
      },
    ),
    // ==========Pay経由で表示==========
    // Pay ->　支払い
    GoRoute(
      path: PayPayment.routeName,
      builder: (context, state) {
        return const PayPayment();
      },
    ),
    // Pay -> 設定画面
    GoRoute(
      path: PaySettingPage.routeName,
      builder: (context, state) {
        return const PaySettingPage();
      },
    ),
    // ==========注文完了画面==========
    GoRoute(
      path: OrderSuccessScreen.routeName,
      builder: (context, state) {
        final extra = state.extra;
        final selectedStore = extra is Map<String, dynamic> ? extra['store'] : null;
        if (selectedStore is! MobileOrderCompletion) {
          return _invalidExtraScreen(context, state);
        }
        return OrderSuccessScreen(selectedStore: selectedStore);
      },
    ),
    // ==========eチケット関係==========
    GoRoute(
      path: GiftEgift.routeName,
      pageBuilder: (context, state) => _buildPageWithAnimationFromRightToLeft(const GiftEgift()),
    ),
    // ====================店舗側====================
    GoRoute(
      path: StoreSideOrderList.routeName,
      builder: (context, state) => const StoreSideOrderList(),
    ),
    // 店舗側の注文の詳細（extra に StoreOrder が必須）
    GoRoute(
      path: StoreSideOrderDetail.routeName,
      builder: (context, state) {
        final order = state.extra;
        if (order is! StoreOrder) {
          return _invalidExtraScreen(context, state);
        }
        return StoreSideOrderDetail(order: order);
      },
    ),
    // 店舗側の設定（パスキーとログアウト）
    GoRoute(
      path: StoreSideSetting.routeName,
      builder: (context, state) => const StoreSideSetting(),
    ),
    // 店舗側の設定 -> パスキー設定（利用者側の画面を、そのまま使う）
    GoRoute(
      path: StoreSideSetting.passkeyRouteName,
      pageBuilder: (context, state) =>
          _buildPageWithAnimationFromBottomToTop(const PasskeySetting()),
    ),
    // 管理者の MFA（認証アプリの登録と 6 桁コードの検証）。済んだあとの遷移先は redirect クエリ
    GoRoute(
      path: AdminMfaScreen.routeName,
      pageBuilder: (context, state) => _buildPageWithAnimationFromBottomToTop(
        AdminMfaScreen(
          redirectTo: AdminMfaScreen.resolveRedirect(
            state.uri.queryParameters[AdminMfaScreen.redirectQueryKey],
          ),
        ),
      ),
    ),
    // 店舗側の設定 -> 店舗アカウントの追加（管理者専用）
    GoRoute(
      path: StoreSideSetting.createStoreAccountRouteName,
      pageBuilder: (context, state) =>
          _buildPageWithAnimationFromBottomToTop(const CreateStoreAccountScreen()),
    ),
  ];

  /// 画面遷移アニメーション:右から左へスライドイン
  static CustomTransitionPage<void> _buildPageWithAnimationFromRightToLeft(Widget page) {
    return CustomTransitionPage<void>(
      child: page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final Offset begin = Offset(1.0, 0.0); // 右から左へスライド
        final Animatable<Offset> tween = Tween(
          begin: begin,
          end: Offset.zero,
        ).chain(CurveTween(curve: Curves.easeInOut));
        final Animation<Offset> offsetAnimation = animation.drive(tween);
        return SlideTransition(position: offsetAnimation, child: child);
      },
    );
  }

  /// 画面遷移アニメーション:下から上へスライドイン
  static CustomTransitionPage<void> _buildPageWithAnimationFromBottomToTop(Widget page) {
    return CustomTransitionPage<void>(
      child: page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final Offset begin = Offset(0.0, 1.0); // 下から上へスライド
        final Animatable<Offset> tween = Tween(
          begin: begin,
          end: Offset.zero,
        ).chain(CurveTween(curve: Curves.easeInOut));
        final Animation<Offset> offsetAnimation = animation.drive(tween);
        return SlideTransition(position: offsetAnimation, child: child);
      },
    );
  }
}
