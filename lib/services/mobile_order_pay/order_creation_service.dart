import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/models/order.dart';
import '../../core/models/order_detail.dart';
import '../../core/services/logger_service.dart';
import '../../data/repository/order.dart';

class OrderService {
  OrderService(this._orderRepository);
  final OrderRepository _orderRepository;

  String generateRandomString(int length) {
    const String chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final Random random = Random.secure();
    final String randomStr = List.generate(
      length,
      (index) => chars[random.nextInt(chars.length)],
    ).join();
    return 'order_${randomStr}_001';
  }

  /// 注文と注文詳細を一括で登録する（トランザクション使用）
  Future<Map<String, dynamic>> createOrderWithDetail({
    required String storeNumber,
    required int usage,
    required int orderType,
    required String pickupNumber,
    required int priceWithoutTax,
    required int priceWithTax,
    required int taxRate,
    required String paymentMethod,
    required List<OrderDetailItem> orderDetails,
  }) async {
    // オーダーIDを生成
    final String orderId = generateRandomString(16);

    try {
      return await _orderRepository.createOrderWithDetail(
        orderId: orderId,
        storeNumber: storeNumber,
        usage: usage,
        orderType: orderType,
        pickupNumber: pickupNumber,
        priceWithoutTax: priceWithoutTax,
        priceWithTax: priceWithTax,
        taxRate: taxRate,
        paymentMethod: paymentMethod,
        orderDetails: orderDetails,
      );
    } on PostgrestException {
      // サーバーの拒否（点数・回数の上限など）を、コード（SQLSTATE）つきのまま呼び出し元へ渡す
      rethrow;
    } catch (e) {
      throw Exception('Failed to create order: $e');
    }
  }

  // オーダーIDでオーダーを検索する
  Future<Order?> getOrderById(String orderId) async {
    try {
      return await _orderRepository.getOrderById(orderId);
    } catch (e) {
      LoggerService.warn('オーダー検索エラー: $e');
      rethrow;
    }
  }
}
