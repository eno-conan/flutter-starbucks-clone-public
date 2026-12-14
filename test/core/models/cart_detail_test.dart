import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/core/models/cart_detail.dart';

void main() {
  // get_cart_details RPC の戻り値と同じ形（image_url は OrderRepository が付与する）
  final baseJson = <String, dynamic>{
    'item_index': 1,
    'product_id': 7,
    'product_name': 'モカ',
    'temperature_type_id': 1,
    'type_name': 'HOT',
    'size_id': 1,
    'size_name': 'Short',
    'count': 1,
    'subtotal_without_tax': 400,
  };

  group('CartDetail.imageUrl', () {
    test('image_url があれば imageUrl として保持すること', () {
      final detail = CartDetail.fromJson({
        ...baseJson,
        'image_url': 'https://example.com/products/mocha.png',
      });

      expect(detail.imageUrl, 'https://example.com/products/mocha.png');
      expect(detail.toJson()['image_url'], 'https://example.com/products/mocha.png');
    });

    test('image_url が無い・null のときは imageUrl が null で、JSON にも含めないこと', () {
      final withoutKey = CartDetail.fromJson(baseJson);
      final withNull = CartDetail.fromJson({...baseJson, 'image_url': null});

      expect(withoutKey.imageUrl, isNull);
      expect(withNull.imageUrl, isNull);
      expect(withoutKey.toJson().containsKey('image_url'), isFalse);
    });
  });
}
