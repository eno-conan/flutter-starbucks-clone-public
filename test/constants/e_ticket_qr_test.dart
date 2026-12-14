import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/constants/e_ticket_qr.dart';

/// 期待する挙動（設計書 0015 の 3.4）:
/// - QR の値は、誰の（user_id）どの（user_ticket_id）e チケットかを識別できる
/// - 形式は `eticket:v1:<user_id>:<user_ticket_id>`
/// - 大きさは、支払い用 QR（size 100）の 7 割で、余白もその比に合わせる
void main() {
  group('buildETicketQrData', () {
    test('利用者 ID とチケット ID から、eticket:v1 の形式の値を作ること', () {
      final data = buildETicketQrData(
        userId: '123e4567-e89b-12d3-a456-426614174000',
        userTicketId: 42,
      );

      expect(data, 'eticket:v1:123e4567-e89b-12d3-a456-426614174000:42');
    });

    test('チケットが違えば、値も違うこと', () {
      final a = buildETicketQrData(userId: 'u1', userTicketId: 1);
      final b = buildETicketQrData(userId: 'u1', userTicketId: 2);

      expect(a, isNot(b));
    });
  });

  group('QR の大きさ', () {
    test('支払い用 QR（size 100、余白 10）の 7 割であること', () {
      expect(eTicketQrSize, 100 * 0.7);
      expect(eTicketQrPadding, const EdgeInsets.all(10 * 0.7));
    });
  });
}
