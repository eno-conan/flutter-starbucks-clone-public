import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../../constants/design_tokens.g.dart';
import '../../../../../constants/order_limits.dart';
import '../../../../../core/models/cart.dart';
import '../../../../../core/models/cart_detail.dart';
import '../../../../../provider/repository_providers.dart';
import '../../../../../provider/service_providers.dart';
import '../../../../../shared/widgets/dialogs/product_delete_confirmation_dialog.dart';
import '../../../../../shared/widgets/texts/my_custom_text.dart';
import '../../../../../shared/widgets/texts/order_item_limit_message.dart';
import '../../mobileorder_tab_container.dart';
import '../products.dart';

final formatter = NumberFormat('#,###');

/// 商品選択エリア
class SelectedProductSection extends ConsumerWidget {
  const SelectedProductSection({
    super.key,
    required this.cart,
    required this.cartDetailsData,
    required this.onRefreshCart,
  });
  final Cart? cart;
  final List<CartDetail>? cartDetailsData;
  final Future<void> Function() onRefreshCart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (cartDetailsData == null) {
      // 商品がない場合の表示
      return TileNotExistAnyProduct(cart: cart);
    } else {
      // SliverListを使用して商品リストを表示
      return SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            if (index < cartDetailsData!.length) {
              final product = cartDetailsData![index];
              return TileProductInfo(product: product, index: index, onRefreshCart: onRefreshCart);
            } else {
              // リストの最後の1つの要素として表示
              final totalCount = cartDetailsData!.fold<int>(0, (sum, item) => sum + item.count);
              return MaterialGoSelectProductWhenProductIsNotEmpty(
                enabled: totalCount < maxOrderItemCount,
              );
            }
          },
          childCount: cartDetailsData!.length + 1, // 商品の数 + 1（商品追加用）
        ),
      );
    }
  }
}

/// 商品がない場合の表示
class TileNotExistAnyProduct extends StatelessWidget {
  const TileNotExistAnyProduct({super.key, required this.cart});
  final Cart? cart;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Material(
        color: Colors.white,
        child: InkWell(
          onTap: cart != null
              ? () {
                  context.go(
                    '${MobileOrderTabContainer.routeName}${MobileOrderProducts.routeName}',
                  );
                }
              : null,
          child: Container(
            height: 70,
            padding: const EdgeInsets.symmetric(horizontal: 15),
            width: double.infinity,
            decoration: BoxDecoration(
              border: Border.symmetric(
                horizontal: BorderSide(color: DesignTokens.colorSemanticBorderDefault, width: 0.25),
              ),
            ),
            child: Row(
              mainAxisAlignment: .center,
              children: [
                MyCustomText(
                  text: '商品を選択してください',
                  textColor: cart != null ? Colors.black : Colors.grey,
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
    );
  }
}

/// 各商品情報を設定
class TileProductInfo extends ConsumerWidget {
  const TileProductInfo({
    super.key,
    required this.product,
    required this.index,
    required this.onRefreshCart,
  });
  final CartDetail product;
  final int index;
  final Future<void> Function() onRefreshCart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Material(
      color: Colors.white,
      child: Container(
        // 商品名の折り返しや文字の拡大で伸びるよう、高さは最低値にする（#1397）
        constraints: const BoxConstraints(minHeight: 70),
        padding: const EdgeInsets.symmetric(horizontal: 15),
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border.symmetric(
            horizontal: BorderSide(color: DesignTokens.colorSemanticBorderDefault, width: 0.25),
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8.0),
              child: _CartProductImage(imageUrl: product.imageUrl),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: .start,
                children: [
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 5,
                    children: [
                      MyCustomText(
                        text: product.sizeName ?? '',
                        textColor: Colors.black,
                        fontSize: 16,
                      ),
                      MyCustomText(
                        text: product.productName ?? '',
                        textColor: Colors.black,
                        fontSize: 16,
                        softwrap: true,
                      ),
                      MyCustomText(
                        text: '${product.count}点',
                        textColor: Colors.black,
                        fontSize: 16,
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  GestureDetector(
                    onTap: () {
                      showProductDeleteConfirmationDialog(context, () async {
                        final cartRepository = ref.read(cartRepositoryProvider);
                        final authService = ref.read(authServiceProvider);
                        // カート詳細テーブルの対象データ削除
                        await cartRepository.deleteCartDetail(
                          authService.getUserId(),
                          product.itemIndex,
                        );
                        // 再取得して表示情報の更新
                        await onRefreshCart();
                      });
                    },
                    child: MyCustomText(
                      text: '削除',
                      textColor: Colors.black54,
                      fontSize: 14,
                      isUnderline: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ),
            ),
            const SizedBox(width: 10),
            MyCustomText(
              text: '¥${formatter.format(product.subtotalWithoutTax)}',
              textColor: Colors.black,
              fontSize: 16,
            ),
          ],
        ),
      ),
    );
  }
}

// カート内商品のサムネイル。画像未設定・読み込み失敗時は従来のサンプル画像を表示する
class _CartProductImage extends StatelessWidget {
  const _CartProductImage({required this.imageUrl});

  final String? imageUrl;

  static const double _size = 50;
  static const String _placeholderAsset = 'assets/starbucks/png/product_1.png';

  @override
  Widget build(BuildContext context) {
    final url = imageUrl;
    if (url == null || url.isEmpty) {
      return Image.asset(_placeholderAsset, height: _size, width: _size, fit: BoxFit.cover);
    }
    return Image.network(
      url,
      height: _size,
      width: _size,
      fit: BoxFit.cover,
      // メモリ効率化: 表示サイズ（50px）の数倍でデコード
      cacheWidth: 150,
      errorBuilder: (context, error, stackTrace) =>
          Image.asset(_placeholderAsset, height: _size, width: _size, fit: BoxFit.cover),
    );
  }
}

/// 商品追加用のWidget
class MaterialGoSelectProductWhenProductIsNotEmpty extends StatelessWidget {
  const MaterialGoSelectProductWhenProductIsNotEmpty({super.key, this.enabled = true});

  /// false のとき押せなくする（カートの点数が注文の上限に達している）
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final contentColor = enabled ? Colors.black : DesignTokens.colorSemanticTextSecondary;
    return Material(
      color: Colors.white,
      child: Column(
        children: [
          InkWell(
            onTap: enabled
                ? () {
                    // 商品一覧画面へ遷移
                    context.go(
                      '${MobileOrderTabContainer.routeName}${MobileOrderProducts.routeName}',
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
                    width: 0.5,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.add_circle_outline, size: 28, color: contentColor),
                  const SizedBox(width: 15),
                  MyCustomText(text: '商品を追加する', textColor: contentColor, fontSize: 16),
                  const Spacer(),
                  Column(
                    mainAxisAlignment: .center,
                    children: [
                      Icon(Icons.arrow_forward_ios_rounded, color: contentColor, size: 16),
                    ],
                  ),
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
    );
  }
}
