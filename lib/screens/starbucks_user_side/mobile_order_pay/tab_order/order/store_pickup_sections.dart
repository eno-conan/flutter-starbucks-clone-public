import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../../constants/design_tokens.g.dart';
import '../../../../../constants/order_type.dart';
import '../../../../../core/models/cart.dart';
import '../../../../../provider/connectivity_check_provider.dart';
import '../../../../../shared/widgets/dialogs/offline_dialog.dart';
import '../../../../../shared/widgets/texts/my_custom_text.dart';
import '../../mobileorder_tab_container.dart';
import '../../store/store_selection.dart';
import '../pickup_method.dart';

/// 店舗選択エリア
class SelectedStoreSection extends ConsumerWidget {
  const SelectedStoreSection({super.key, required this.cart});
  final Cart? cart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connectivity = ref.watch(connectivityCheckProvider);
    return SliverToBoxAdapter(
      child: Column(
        mainAxisAlignment: .center,
        children: [
          Material(
            color: Colors.white,
            child: InkWell(
              onTap: () {
                final isOffline = connectivity.when(
                  data: (results) =>
                      results.isEmpty || results.every((r) => r == ConnectivityResult.none),
                  loading: () => true,
                  error: (_, _) => true,
                );

                if (isOffline) {
                  showOfflineDialog(context);
                  return;
                }
                context.go('${MobileOrderTabContainer.routeName}${StoreSelect.routeName}');
              },
              child: Container(
                height: cart == null ? 70 : 100,
                padding: const EdgeInsets.symmetric(horizontal: 15),
                width: double.infinity,
                decoration: BoxDecoration(
                  border: Border.symmetric(
                    horizontal: BorderSide(
                      color: DesignTokens.colorSemanticBorderDefault,
                      width: 0.25,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: .center,
                  children: [
                    Column(
                      crossAxisAlignment: .start,
                      mainAxisAlignment: .center,
                      children: cart == null
                          ? [
                              const MyCustomText(
                                text: 'お店を選択してください',
                                textColor: Colors.black,
                                fontSize: 16,
                              ),
                            ]
                          : [
                              MyCustomText(
                                text: cart?.storeName ?? '',
                                textColor: DesignTokens.colorSemanticTextMuted,
                                fontSize: 14,
                              ),
                              const MyCustomText(
                                text: '約5～10分後',
                                textColor: Colors.black,
                                fontSize: 16,
                              ),
                              const MyCustomText(
                                text: '※注文状況により変動します',
                                textColor: DesignTokens.colorSemanticTextMuted,
                                fontSize: 12,
                              ),
                            ],
                    ),
                    const Spacer(),
                    const Column(
                      mainAxisAlignment: .center,
                      children: [Icon(Icons.arrow_forward_ios_rounded, size: 16)],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 利用方法選択
class SelectedPickupMethodSection extends ConsumerWidget {
  const SelectedPickupMethodSection({super.key, required this.cart});
  final Cart? cart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connectivity = ref.watch(connectivityCheckProvider);
    return SliverToBoxAdapter(
      child: Column(
        mainAxisAlignment: .center,
        children: [
          Material(
            color: Colors.white,
            child: InkWell(
              onTap: cart != null
                  ? () {
                      final isOffline = connectivity.when(
                        data: (results) =>
                            results.isEmpty || results.every((r) => r == ConnectivityResult.none),
                        loading: () => true,
                        error: (_, _) => true,
                      );

                      if (isOffline) {
                        showOfflineDialog(context);
                        return;
                      }
                      context.go(
                        '${MobileOrderTabContainer.routeName}${MobileOrderPickupMethod.routeName}',
                      );
                    }
                  : null,
              child: Container(
                height: 70,
                padding: const EdgeInsets.symmetric(horizontal: 15),
                width: double.infinity,
                decoration: BoxDecoration(
                  border: Border.symmetric(
                    horizontal: BorderSide(
                      color: DesignTokens.colorSemanticBorderDefault,
                      width: 0.25,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: .center,
                  children: [
                    // usage の値（1: 店内 / 2: 持ち帰り / 3: ドライブスルー）をそのまま表示する。
                    // 以前は持ち帰り以外をすべて「店内飲食」と表示しており、
                    // ドライブスルー選択時も店内飲食に見えていた。
                    MyCustomText(
                      text: cart?.usage == null
                          ? OrderType.insideStore.label
                          : OrderTypeHelper.fromValue(cart!.usage!).label,
                      textColor: Colors.black,
                      fontSize: 16,
                    ),
                    const Spacer(),
                    Column(
                      mainAxisAlignment: .center,
                      children: [
                        Icon(
                          Icons.arrow_forward_ios_rounded,
                          color: cart != null ? Colors.black : Colors.grey,
                          size: 16,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
