import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/ordinal_choice_resolver.dart';

void main() {
  group('OrdinalChoiceResolver', () {
    group('resolve', () {
      // 選択肢が3件のときの、発話 → 0 始まりの index
      const resolvedWithThree = <String, int>{
        // N番目・N個目・Nつ目（算用数字・全角数字・漢数字・ひらがな）
        '二つ目で': 1,
        '2番目': 1,
        '２つ目': 1,
        'ふたつ目': 1,
        '１番目': 0,
        '一個目': 0,
        '3個目': 2,
        'ひとつ目': 0,
        'みっつ目の': 2,
        // 先頭・末尾を指す表現
        '一番上の': 0,
        'いちばん上': 0,
        '最初の': 0,
        '最初': 0,
        '先頭': 0,
        '最後の': 2,
        '最後': 2,
        '一番下': 2,
        'いちばん下': 2,
        // 付随語
        '三つ目をお願いします': 2,
        '二つ目のやつ': 1,
        '二つ目のやつでお願いします': 1,
        '二つ目の商品': 1,
        '二つ目にします': 1,
        '二つ目にする': 1,
        '二つ目ください': 1,
        '二つ目で頼む': 1,
        '最後のやつをお願い': 2,
        // 空白・句読点・感嘆符は取り除く
        '2番目 で': 1,
        '二つ目で！': 1,
        '二つ目、お願いします。': 1,
      };

      for (final entry in resolvedWithThree.entries) {
        test('「${entry.key}」は、3件のうち index ${entry.value} を指すこと', () {
          // Act
          final index = OrdinalChoiceResolver.resolve(entry.key, 3);

          // Assert
          expect(index, entry.value);
        });
      }

      test('9番目まで指定できること', () {
        // Act & Assert
        expect(OrdinalChoiceResolver.resolve('九つ目', 9), 8);
        expect(OrdinalChoiceResolver.resolve('9番目', 9), 8);
        expect(OrdinalChoiceResolver.resolve('ここのつ目', 9), 8);
      });

      test('選択肢が1件なら、最初も最後も同じ index を指すこと', () {
        // Act & Assert
        expect(OrdinalChoiceResolver.resolve('最初の', 1), 0);
        expect(OrdinalChoiceResolver.resolve('最後の', 1), 0);
      });

      test('序数以外の内容が多い発話は解決せず、モデルに任せること', () {
        // Act & Assert
        expect(OrdinalChoiceResolver.resolve('二つ目のサイズを大きく', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('2つ目の店舗の営業時間は？', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('二つ目のカフェラテをホットで', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('最初からやり直す', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('一番上の商品の値段は？', 3), isNull);
      });

      test('序数でない発話は解決しないこと', () {
        // Act & Assert
        expect(OrdinalChoiceResolver.resolve('カフェラテ', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('ホットで', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('お願いします', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('  ', 3), isNull);
      });

      test('「真ん中」は対応しないこと', () {
        // Act & Assert
        expect(OrdinalChoiceResolver.resolve('真ん中', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('真ん中のやつ', 3), isNull);
      });

      test('選択肢の件数を超える序数は解決しないこと', () {
        // Act & Assert
        expect(OrdinalChoiceResolver.resolve('四つ目', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('五つ目で', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('二つ目', 1), isNull);
      });

      test('0・負・2桁の序数は解決しないこと', () {
        // Act & Assert
        expect(OrdinalChoiceResolver.resolve('0番目', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('０つ目', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('-1番目', 3), isNull);
        expect(OrdinalChoiceResolver.resolve('10番目', 10), isNull);
      });

      test('選択肢が無い（0件以下）ときは、先頭・末尾の指定でも解決しないこと', () {
        // Act & Assert
        expect(OrdinalChoiceResolver.resolve('最初の', 0), isNull);
        expect(OrdinalChoiceResolver.resolve('最後の', 0), isNull);
        expect(OrdinalChoiceResolver.resolve('二つ目', 0), isNull);
        expect(OrdinalChoiceResolver.resolve('二つ目', -1), isNull);
      });
    });
  });
}
