import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../../constants/design_tokens.g.dart';
import '../../../../../constants/my_colors.dart';
import '../../../../../provider/connectivity_check_provider.dart';
import '../../../../../shared/widgets/dialogs/offline_dialog.dart';
import '../../../../../shared/widgets/texts/my_custom_text.dart';
import '../../../../../shared/widgets/texts/order_item_limit_message.dart';
import '../../mobileorder_tab_container.dart';
import '../conversational_order.dart';

/// チャット注文への導線
///
/// チャットで決めた店舗・利用方法・商品はカートに反映され、この注文確認画面に表示される。
class ConversationalOrderEntrySection extends ConsumerWidget {
  const ConversationalOrderEntrySection({super.key, this.enabled = true});

  /// false のとき押せなくする（カートの点数が注文の上限に達している）
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connectivity = ref.watch(connectivityCheckProvider);
    final contentColor = enabled ? MyColors.greenText : DesignTokens.colorSemanticTextSecondary;
    return SliverToBoxAdapter(
      child: Material(
        color: Colors.white,
        child: Column(
          children: [
            InkWell(
              onTap: !enabled
                  ? null
                  : () {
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
                        '${MobileOrderTabContainer.routeName}${MobileOrderConversationalOrder.routeName}',
                      );
                    },
              child: Container(
                height: 56,
                padding: const EdgeInsets.symmetric(horizontal: 15),
                width: double.infinity,
                decoration: const BoxDecoration(
                  border: Border.symmetric(
                    horizontal: BorderSide(color: Color(0xFFD8D8D8), width: 0.25),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.chat_bubble_outline, color: contentColor, size: 20),
                    const SizedBox(width: 8),
                    MyCustomText(text: 'チャットで注文する（試験中）', textColor: contentColor, fontSize: 16),
                    const Spacer(),
                    Icon(Icons.arrow_forward_ios_rounded, size: 16, color: contentColor),
                  ],
                ),
              ),
            ),
            if (!enabled)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 15, vertical: 8),
                child: OrderItemLimitMessage(),
              ),
          ],
        ),
      ),
    );
  }
}
