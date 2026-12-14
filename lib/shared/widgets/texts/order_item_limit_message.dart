import 'package:flutter/material.dart';

import '../../../constants/my_colors.dart';
import '../../../constants/order_limits.dart';
import 'my_custom_text.dart';

/// 商品の合計点数が上限に達したときの警告（「残高が不足しています」と同じ見た目）
class OrderItemLimitMessage extends StatelessWidget {
  const OrderItemLimitMessage({super.key});

  @override
  Widget build(BuildContext context) {
    return const Row(
      mainAxisAlignment: .end,
      spacing: 5,
      children: [
        Icon(Icons.warning, color: MyColors.errorMessageText),
        MyCustomText(
          text: orderItemLimitMessage,
          textColor: MyColors.errorMessageText,
          fontWeight: FontWeight.bold,
        ),
      ],
    );
  }
}
