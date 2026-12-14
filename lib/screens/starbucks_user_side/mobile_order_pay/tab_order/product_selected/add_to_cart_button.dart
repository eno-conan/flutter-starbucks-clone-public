import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../../constants/design_tokens.g.dart';
import '../../../../../constants/my_colors.dart';
import '../../../../../core/models/cart_detail.dart';
import '../../../../../core/models/product_detail.dart';
import '../../../../../provider/repository_providers.dart';
import '../../../../../provider/service_providers.dart';
import '../../../../../shared/widgets/dialogs/error_dialog.dart';
import '../../../../../shared/widgets/texts/my_custom_text.dart';
import '../../mobileorder_tab_container.dart';
import 'common_widgets.dart';

/// Widget for add to cart button with functionality
class AddToCartButton extends ConsumerWidget {
  const AddToCartButton({
    super.key,
    required this.product,
    required this.selectedHotIcedIndex,
    required this.selectedSizeIndex,
    required this.selectedCount,
    this.enabled = true,
  });

  final ProductDetail product;
  final int selectedHotIcedIndex;
  final int selectedSizeIndex;
  final int selectedCount;

  /// false のとき「決定する」を非活性にする（注文の点数の上限）
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PaddingContents(
      body: Row(
        mainAxisAlignment: .end,
        children: [
          SizedBox(
            width: 100, // 幅を広げる
            child: FloatingActionButton(
              elevation: 1,
              heroTag: null,
              onPressed: !enabled
                  ? null
                  : () async {
                      try {
                        final authService = ref.read(authServiceProvider);
                        final cartRepository = ref.read(cartRepositoryProvider);
                        final userId = authService.getUserId();
                        // 削除で歯抜けになっても主キーが重複しないよう最大値+1で採番する
                        final itemIndex = await cartRepository.getNextItemIndex(userId);
                        // 追加するデータの準備
                        // 温度・サイズは選択肢の並び順（index+1）ではなくカタログIDで登録する
                        // （例: Tall のみの商品で index+1 だと Short として登録されていた）
                        final CartDetail cartDetail = CartDetail(
                          userId: userId,
                          itemIndex: itemIndex,
                          productId: product.id,
                          temperatureTypeId: product.temperatureTypeIds[selectedHotIcedIndex],
                          sizeId: product.sizeIds[selectedSizeIndex],
                          count: selectedCount,
                          subtotalWithoutTax: product.price[selectedSizeIndex] * selectedCount,
                        );
                        // データ追加
                        await cartRepository.insertCartDetail(cartDetail);
                        // モバイルオーダートップに戻る
                        if (context.mounted) {
                          context.go(MobileOrderTabContainer.routeName);
                        }
                      } catch (e) {
                        if (context.mounted) {
                          showErrorDialog(context, '商品のカート追加失敗：$e');
                        }
                      }
                    },
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32.0)),
              backgroundColor: enabled
                  ? MyColors.fabGreenButton
                  : DesignTokens.colorSemanticTextSecondary,
              child: const MyCustomText(text: '決定する', fontSize: 18, textColor: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}
