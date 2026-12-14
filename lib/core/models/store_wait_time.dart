/// 店舗待ち時間のModel
class StoreWaitTime {
  const StoreWaitTime({
    required this.storeNumber,
    required this.totalStaff,
    required this.cookingStaff,
    required this.preparingItems,
    required this.isOpen,
  });

  factory StoreWaitTime.fromJson(Map<String, dynamic> json) {
    return StoreWaitTime(
      storeNumber: json['store_number'] as String,
      totalStaff: (json['total_staff'] as num).toInt(),
      cookingStaff: (json['cooking_staff'] as num).toInt(),
      preparingItems: (json['preparing_items'] as num).toInt(),
      isOpen: json['is_open'] as bool,
    );
  }

  final String storeNumber;
  final int totalStaff;
  final int cookingStaff;
  final int preparingItems;
  final bool isOpen;

  String get waitTimeLabel {
    if (!isOpen) {
      return '受付時間外';
    }
    if (cookingStaff == 0) {
      return '15分以上';
    }
    final itemsPerStaff = preparingItems / cookingStaff;
    if (itemsPerStaff <= 2) {
      return '3〜5分';
    }
    if (itemsPerStaff <= 5) {
      return '5〜10分';
    }
    if (itemsPerStaff <= 8) {
      return '10〜15分';
    }
    return '15分以上';
  }
}
