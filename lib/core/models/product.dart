import 'package:intl/intl.dart';

final _formatter = NumberFormat('#,###');

// モデルクラス
class Product {
  Product({
    required this.id,
    required this.name,
    required this.imagePath,
    required this.imageUrl,
    required this.description,
    required this.category,
    required this.priceList,
  });

  factory Product.fromJson(Map<String, dynamic> json) {
    // 金額に関する調整
    final List<dynamic> priceData = json['price'] as List<dynamic>;
    final List<int> priceList = priceData.cast<num>().map((item) => item.toInt()).toList();
    return Product(
      id: json['product_id'] as int,
      name: json['product_name'] as String,
      imagePath: json['product_image_path'] as String? ?? '',
      imageUrl: json['image_url'] as String? ?? '',
      description: json['description'] as String? ?? '',
      category: json['category_name'] as String? ?? '',
      priceList: priceList,
    );
  }

  final int id;
  final String name;
  final String imagePath;
  String imageUrl;
  final String description;
  final String category;
  final List<int> priceList;

  // JSONに変換するメソッド
  Map<String, dynamic> toJson() {
    return {
      'product_id': id,
      'product_name': name,
      'product_image_path': imagePath,
      'image_url': imageUrl,
      'description': description,
      'category_name': category,
      'price': priceList,
    };
  }

  // 商品一覧画面の表示用フォーマット
  String get formattedPrice {
    if (priceList.length <= 1) {
      // サイズが1以下の場合の処理
      return priceList.isEmpty ? '¥0' : '¥${_formatter.format(priceList[0])}';
    } else {
      // サイズが2以上の場合の処理
      // 例：最小値と最大値を表示
      final int minPrice = priceList.reduce((a, b) => a < b ? a : b);
      final int maxPrice = priceList.reduce((a, b) => a > b ? a : b);
      return '¥${_formatter.format(minPrice)} ~ ¥${_formatter.format(maxPrice)}';
    }
  }

  @override
  String toString() {
    return 'Product('
        'id: $id, '
        'name: $name, '
        'imagePath: $imagePath, '
        'imageUrl: $imageUrl, '
        'description: $description, '
        'category: $category, '
        'priceList: $priceList'
        ')';
  }
}
