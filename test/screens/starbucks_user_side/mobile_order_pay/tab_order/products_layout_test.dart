import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/core/models/product.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/products.dart';
import 'package:testingapp/services/mobile_order_pay/tab_order/product_catalog_service.dart';

import '../../../../helpers/fake_network_image.dart';
import '../../../../helpers/layout_matrix.dart';
import '../../../../helpers/tier1_screen.dart';

// 商品一覧のはみ出しを確かめる（#1406）。
//
// 期待する挙動: 長い商品名・価格でも、カテゴリごとの 3 列のグリッドがはみ出さずに並ぶ。

class _MockProductCatalogService extends Mock implements ProductCatalogService {}

Product _product(int id, String name, String category) => Product(
  id: id,
  name: name,
  imagePath: '',
  imageUrl: 'https://example.com/$id.png',
  description: '',
  category: category,
  priceList: const [400, 450, 500, 550],
);

void main() {
  testLayoutMatrix('商品一覧', (tester, size) async {
    useFakeNetworkImages();
    final service = _MockProductCatalogService();
    when(() => service.getProductsByCategory()).thenAnswer(
      (_) async => <String, List<Product>>{
        'フラペチーノ®': [
          _product(1, 'ダーク モカ チップ クリーム フラペチーノ®', 'フラペチーノ®'),
          _product(2, 'ストロベリー ベリー ヨーグルト フラペチーノ®', 'フラペチーノ®'),
          _product(3, 'ドリップ', 'フラペチーノ®'),
        ],
        'その他': [_product(4, 'アーモンド ミルク ラテ（ホット）', 'その他')],
      },
    );

    await pumpScreen(
      tester,
      const MobileOrderProducts(),
      size: size,
      overrides: [productCatalogServiceProvider.overrideWithValue(service)],
    );
    await tester.pump();
    // 画像のデコードは実時間で進むので、待ってから描画する（待たないと読み込み中のスピナーが回り続ける）
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();

    expect(find.text('ダーク モカ チップ クリーム フラペチーノ®'), findsOneWidget, reason: '商品が表示されていること');
  });
}
