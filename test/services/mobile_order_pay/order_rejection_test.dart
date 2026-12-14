import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/constants/order_limits.dart';
import 'package:testingapp/services/mobile_order_pay/order_rejection.dart';

/// 期待する挙動（Issue #1262）: サーバーが注文を拒否したとき、点数の上限（ORD01）と
/// 回数の上限（54000）だけは、利用者に理由を案内する。他の失敗は一般的な失敗の表示のままにする。
/// 判定はコード（SQLSTATE）だけで行い、サーバーの文言には依存しない。
void main() {
  group('orderRejectionMessage', () {
    test('ORD01（点数の上限）のとき、点数の案内を返すこと', () {
      final message = orderRejectionMessage(
        const PostgrestException(message: 'サーバーの文言は何でもよい', code: 'ORD01'),
      );

      expect(message, 'オーダーは10点まででお願いします。');
      expect(message, orderItemLimitMessage);
    });

    test('54000（回数の上限）のとき、回数の案内を返すこと', () {
      final message = orderRejectionMessage(
        const PostgrestException(message: 'サーバーの文言は何でもよい', code: '54000'),
      );

      expect(message, 'オーダーは、1時間で3回までです。');
      expect(message, orderRateLimitMessage);
    });

    test('22023（その他の不正入力）や、コードが無い失敗は null を返すこと', () {
      expect(
        orderRejectionMessage(const PostgrestException(message: '金額が一致しません', code: '22023')),
        isNull,
      );
      expect(orderRejectionMessage(const PostgrestException(message: 'コード無し')), isNull);
    });

    test('Postgrest 以外の例外は null を返すこと', () {
      expect(orderRejectionMessage(Exception('ネットワークエラー')), isNull);
      expect(orderRejectionMessage('文字列'), isNull);
    });
  });
}
