import 'package:flutter/material.dart';
import 'package:testingapp/screens/starbucks_user_side/map/bubble.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

void main() {
  testLayoutMatrix('地図の吹き出し', (tester, size) async {
    // CustomInfoWindow と同じく、固定の高さの枠に入れて下端に揃える
    await pumpScreen(
      tester,
      Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: size.width - 32,
            height: bubbleFrameHeight,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Bubble(storeName: '浅草雷門店', width: size.width * 0.7),
            ),
          ),
        ),
      ),
      size: size,
    );
  });
}
