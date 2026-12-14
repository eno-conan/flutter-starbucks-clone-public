import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/constants/provided_status.dart';

void main() {
  group('ProvidedStatusHelper.tryFromValue', () {
    test('DB の文字列に対応する状態を返すこと', () {
      expect(ProvidedStatusHelper.tryFromValue('pending'), ProvidedStatus.pending);
      expect(ProvidedStatusHelper.tryFromValue('preparing'), ProvidedStatus.preparing);
      expect(ProvidedStatusHelper.tryFromValue('provided'), ProvidedStatus.provided);
      expect(ProvidedStatusHelper.tryFromValue('cancelled'), ProvidedStatus.cancelled);
    });

    test('不明な値と null は null を返すこと', () {
      expect(ProvidedStatusHelper.tryFromValue('unknown'), isNull);
      expect(ProvidedStatusHelper.tryFromValue(''), isNull);
      expect(ProvidedStatusHelper.tryFromValue(null), isNull);
    });
  });

  group('ProvidedStatus.displayName', () {
    test('設計書 0011 の表示名であること（準備完了・受取済）', () {
      expect(ProvidedStatus.pending.displayName, '未受付');
      expect(ProvidedStatus.preparing.displayName, '準備完了');
      expect(ProvidedStatus.provided.displayName, '受取済');
      expect(ProvidedStatus.cancelled.displayName, 'キャンセル');
    });
  });
}
