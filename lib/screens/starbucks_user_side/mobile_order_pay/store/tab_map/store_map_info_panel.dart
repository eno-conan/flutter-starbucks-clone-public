import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../../constants/design_tokens.g.dart';
import '../../../../../core/models/store_mobile_order.dart';
import '../../../../../core/models/store_wait_time.dart';
import '../../../../../provider/service_providers.dart';
import '../../../../../provider/store_wait_time_provider.dart';
import '../../../../../shared/helpers/time_of_day_extension.dart';
import '../../../../../shared/widgets/buttons/store_select_button.dart';
import '../../../../../shared/widgets/texts/my_custom_text.dart';
import '../../mobileorder_tab_container.dart';
import '../../tab_order/pickup_method.dart';

class StoreInfoPanel extends ConsumerWidget {
  const StoreInfoPanel({super.key, required this.selectedMarkerIndex, required this.stores});

  final int? selectedMarkerIndex;
  final List<StoreMobileOrder> stores;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (selectedMarkerIndex == null || selectedMarkerIndex! >= stores.length) {
      return const SizedBox.shrink();
    }

    final store = stores[selectedMarkerIndex!];

    // 対象店舗の待ち時間だけを select で監視する。
    // 他店舗の更新や isLoading の変化では本 Widget は再構築されない。
    final waitTime = ref.watch(
      storeWaitTimeProvider.select((s) => s.storeWaitTimes[store.storeNumber]),
    );

    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(3)),
          border: Border(top: BorderSide(color: DesignTokens.colorSemanticBorderSubtle)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              store.storeName,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(store.address ?? '', style: const TextStyle(fontSize: 14)),
            const SizedBox(height: 8),
            _WaitTimeLabel(waitTime: waitTime, store: store),
            const Spacer(),
            StoreSelectButton(
              store: store,
              onPressed: () async {
                try {
                  await ref.read(cartServiceProvider).addToCartAndNavigate(store: store);
                  if (context.mounted) {
                    context.go(
                      '${MobileOrderTabContainer.routeName}'
                      '${MobileOrderPickupMethod.routeName}',
                    );
                  }
                } catch (e) {
                  if (kDebugMode) {
                    debugPrint('Mapからの注文店舗設定時エラー: $e');
                  }
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _WaitTimeLabel extends StatelessWidget {
  const _WaitTimeLabel({required this.waitTime, required this.store});

  final StoreWaitTime? waitTime;
  final StoreMobileOrder store;

  @override
  Widget build(BuildContext context) {
    final closingTime = store.closingTime;

    if (waitTime == null && closingTime == null) {
      return const SizedBox(height: 20);
    }

    final closingTimeText = '受取終了時間 ${closingTime?.toHHmm() ?? '--:--'}';
    final mainLabel = waitTime == null
        ? null
        : (waitTime!.isOpen ? '受取時間 約${waitTime!.waitTimeLabel}' : waitTime!.waitTimeLabel);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        if (mainLabel != null) MyCustomText(text: mainLabel, fontSize: 14, textColor: Colors.grey),
        MyCustomText(text: closingTimeText, fontSize: 12, textColor: Colors.grey),
      ],
    );
  }
}
