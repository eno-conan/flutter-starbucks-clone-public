import 'package:flutter/material.dart';
import 'package:testingapp/core/models/cart_detail.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/order/product_sections.dart';

import '../../../../../helpers/layout_matrix.dart';
import '../../../../../helpers/tier1_screen.dart';

void main() {
  testLayoutMatrix('カートの商品欄（長い商品名・上限の警告あり）', (tester, size) async {
    await pumpScreen(
      tester,
      Scaffold(
        body: CustomScrollView(
          slivers: [
            SelectedProductSection(
              cart: null,
              cartDetailsData: [
                CartDetail(
                  itemIndex: 0,
                  productId: 1,
                  temperatureTypeId: 1,
                  sizeId: 1,
                  count: 10,
                  subtotalWithoutTax: 99999,
                  productName: 'ダーク モカ チップ クリーム フラペチーノ',
                  sizeName: 'Venti',
                ),
              ],
              onRefreshCart: () async {},
            ),
          ],
        ),
      ),
      size: size,
    );
  });
}
