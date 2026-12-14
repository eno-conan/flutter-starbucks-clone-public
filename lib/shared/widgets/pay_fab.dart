import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../constants/my_colors.dart';
import '../../constants/route_paths.dart';
import 'texts/my_custom_text.dart';

/// 残高表示のFloatButton
class CurrentMoneyBalance extends StatelessWidget {
  const CurrentMoneyBalance({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 60,
      width: 100,
      child: FloatingActionButton(
        heroTag: null, // Disables the hero transition
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32.0)),
        backgroundColor: MyColors.fabGreenButton,
        onPressed: () {
          // 支払い画面へ
          context.push(RoutePaths.payPayment);
        },
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 5,
          children: [
            MyCustomText(
              text: '支払う',
              fontSize: 18,
              textColor: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ],
        ),
      ),
    );
  }
}
