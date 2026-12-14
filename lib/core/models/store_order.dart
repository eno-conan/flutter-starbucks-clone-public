import '../../constants/provided_status.dart';
import '../services/logger_service.dart';

/// 店舗の注文情報（1つの注文IDに紐づく情報）
class StoreOrder {
  StoreOrder({
    required this.orderId,
    required this.storeNumber,
    required this.storeName,
    required this.providedStatus,
    required this.usage,
    required this.pickupNumber,
    required this.createdAt,
    required this.items,
  });
  final String orderId;
  final String storeNumber;
  final String storeName;
  final ProvidedStatus providedStatus;
  final int usage; // 1:店内 2:持ち帰り 3:ドライブスルー
  final String pickupNumber;

  /// 注文時刻（ローカル時刻）
  final DateTime createdAt;
  final List<StoreOrderItem> items;

  /// 注文の合計商品数を計算
  int get totalItemCount {
    return items.fold(0, (sum, item) => sum + item.count);
  }

  /// 利用区分の表示名
  String get usageLabel => usageLabelOf(usage);

  /// 利用区分（1:店内 2:持ち帰り 3:ドライブスルー）の表示名。不明な値は「-」
  static String usageLabelOf(int usage) {
    switch (usage) {
      case 1:
        return '店内';
      case 2:
        return '持ち帰り';
      case 3:
        return 'ドライブスルー';
      default:
        return '-';
    }
  }

  /// JSONから変換するファクトリメソッド（リスト全体を処理）
  ///
  /// 状態（`provided_status`）や注文時刻（`created_at`）が読めない注文は、一覧に含めず、ログに残す。
  static List<StoreOrder> fromJsonList(List<dynamic> jsonList) {
    final ordersMap = <String, StoreOrder>{};
    final skippedOrderIds = <String>{};

    for (final item in jsonList.cast<Map<String, dynamic>>()) {
      try {
        final orderId = item['order_id'].toString();
        if (skippedOrderIds.contains(orderId)) {
          continue;
        }
        final orderItem = StoreOrderItem.fromJson(item);

        if (ordersMap.containsKey(orderId)) {
          ordersMap[orderId]!.items.add(orderItem);
          continue;
        }

        final status = ProvidedStatusHelper.tryFromValue(item['provided_status'] as String?);
        final createdAtRaw = item['created_at'];
        final createdAt = createdAtRaw is String ? DateTime.tryParse(createdAtRaw) : null;
        if (status == null || createdAt == null) {
          LoggerService.warn('店舗側の注文を一覧から除外しました（状態または注文時刻が不明）: orderID=$orderId');
          skippedOrderIds.add(orderId);
          continue;
        }
        ordersMap[orderId] = StoreOrder(
          orderId: orderId,
          storeNumber: item['store_number'].toString(),
          storeName: item['store_name'].toString(),
          providedStatus: status,
          usage: _parseInt(item['usage']),
          pickupNumber: item['pickup_number'].toString(),
          createdAt: createdAt.toLocal(),
          items: [orderItem],
        );
      } catch (e) {
        LoggerService.warn('店舗側の注文の変換に失敗しました', e);
        continue;
      }
    }

    return ordersMap.values.toList();
  }

  /// 安全なint型への変換
  static int _parseInt(dynamic value) {
    if (value is int) {
      return value;
    }
    if (value is String) {
      return int.tryParse(value) ?? 0;
    }
    return 0;
  }

  @override
  String toString() {
    return '''
    StoreOrder {
      orderId: $orderId,
      storeNumber: $storeNumber,
      storeName: $storeName,
      usage: $usageLabel,
      pickupNumber: $pickupNumber,
      itemCount: ${items.length},
      totalQuantity: $totalItemCount,
      items: ${items.map((item) => item.toString()).join('\n    ')}
    }''';
  }
}

/// 店舗注文に含まれる個々の商品
class StoreOrderItem {
  StoreOrderItem({
    required this.detailId,
    required this.productName,
    required this.temperatureType,
    required this.sizeName,
    required this.count,
  });

  factory StoreOrderItem.fromJson(Map<String, dynamic> json) {
    return StoreOrderItem(
      detailId: json['detail_id'].toString(),
      productName: json['product_name'].toString(),
      temperatureType: json['temperature_type'].toString(),
      sizeName: json['size_name'].toString(),
      count: StoreOrder._parseInt(json['count']),
    );
  }
  final String detailId;
  final String productName;
  final String temperatureType; // HOT/ICE
  final String sizeName; // Tall/Grande etc
  final int count;

  Map<String, dynamic> toJson() {
    return {
      'detail_id': detailId,
      'product_name': productName,
      'temperature_type': temperatureType,
      'size_name': sizeName,
      'count': count,
    };
  }

  @override
  String toString() {
    return '''
    StoreOrderItem {
      detailId: $detailId,
      productName: $productName,
      temperatureType: $temperatureType,
      sizeName: $sizeName,
      count: $count
    }''';
  }
}
