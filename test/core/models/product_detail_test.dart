import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/core/models/product_detail.dart';

void main() {
  test('ProductDetail.fromJson が温度・サイズのカタログIDを名前と同じ並びで保持すること', () {
    // get_product_by_id RPC の戻り値と同じ形
    final detail = ProductDetail.fromJson({
      'product_id': 2,
      'product_name': '抹茶ラテ',
      'description': '抹茶とミルクのラテ',
      'product_temperature_types': [
        {
          'temperature_types': {'temperature_type_id': 1, 'type_name': 'HOT'},
        },
        {
          'temperature_types': {'temperature_type_id': 2, 'type_name': 'ICE'},
        },
      ],
      'product_sizes': [
        {
          'price': 350,
          'sizes': {'size_id': 2, 'size_name': 'Tall'},
        },
      ],
    });

    expect(detail.temperatureTypeList, ['HOT', 'ICE']);
    expect(detail.temperatureTypeIds, [1, 2]);
    expect(detail.sizeList, ['Tall']);
    expect(detail.sizeIds, [2]);
    expect(detail.price, [350]);
  });
}
