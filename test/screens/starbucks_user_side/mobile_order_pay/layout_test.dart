import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/core/models/mobile_order_completion.dart';
import 'package:testingapp/core/models/mobile_order_history.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/order_success_screen.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_histories/histories_detail.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

// モバイルオーダー（注文完了、履歴詳細）のはみ出しを確かめる（#1400）。

const String _longStoreName = 'スターバックス コーヒー 東京ミッドタウン日比谷店';
const String _longAddress = '東京都千代田区有楽町一丁目1番2号 東京ミッドタウン日比谷 1階';

void main() {
  testLayoutMatrix('注文完了画面（店舗名・住所が長い）', (tester, size) async {
    await pumpScreen(
      tester,
      OrderSuccessScreen(
        selectedStore: MobileOrderCompletion(
          storeNumber: '1234',
          pickupNumber: 'A-123',
          storeName: _longStoreName,
          address: _longAddress,
        ),
      ),
      size: size,
    );
    await tester.pumpAndSettle();
    expect(find.text('A-123'), findsOneWidget);
  });

  testLayoutMatrix('履歴詳細画面（商品名・店舗名が長い）', (tester, size) async {
    await pumpScreen(
      tester,
      MobileOrderPayTabHistoriesHistoryDetail(
        orderHistory: MobileOrderHistory(
          orderId: 'order-1',
          usage: 1,
          createdAt: DateTime(2026, 11, 23, 12, 30),
          storeNumber: '1234',
          storeName: _longStoreName,
          storeAddress: _longAddress,
          pickupNumber: 'A-123',
          priceWithoutTax: 1280,
          priceWithTax: 1380,
          paymentMethod: 'Starbucks Card',
          items: <MobileOrderHistoryItem>[
            MobileOrderHistoryItem(
              productId: 1,
              productName: 'ダーク モカ チップ クリーム フラペチーノ',
              sizeId: 3,
              sizeName: 'Venti',
              temperatureTypeId: 2,
              temperatureTypeName: 'ICE',
              count: 2,
              subtotalWithoutTax: 1280,
            ),
          ],
        ),
      ),
      size: size,
    );
    await tester.pumpAndSettle();
    expect(find.text('履歴詳細'), findsOneWidget);
  });
}
