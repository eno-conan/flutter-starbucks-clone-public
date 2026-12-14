import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/core/models/order_validation_result.dart';
import 'package:testingapp/data/repository/store.dart';
import 'package:testingapp/services/mobile_order_pay/order_validation_service.dart';
import 'package:testingapp/shared/helpers/time_of_day_extension.dart';

class MockStoreRepository extends Mock implements StoreRepository {}

void main() {
  group('OrderValidationService', () {
    setUpAll(() {
      // any<TimeOfDay>() を使用するためのフォールバック値を登録
      registerFallbackValue(const TimeOfDay(hour: 0, minute: 0));
    });

    late MockStoreRepository storeRepository;
    late OrderValidationService service;

    setUp(() {
      storeRepository = MockStoreRepository();
      service = OrderValidationService(storeRepository);
    });

    group('validateStoreStatus', () {
      const storeNumber = '12345';

      test('閉店15分前より前の場合はValidationSuccessを返すこと', () async {
        // Arrange
        const closingTime = TimeOfDay(hour: 21, minute: 0);
        when(
          () => storeRepository.getStoreClosingTime(storeNumber),
        ).thenAnswer((_) async => closingTime);
        when(() => storeRepository.isWithin15MinutesBeforeClosing(closingTime)).thenReturn(false);

        // Act
        final result = await service.validateStoreStatus(storeNumber);

        // Assert
        expect(result, isA<ValidationSuccess>());
      });

      test('閉店15分前以降の場合はStoreClosingSoonを返すこと', () async {
        // Arrange
        const closingTime = TimeOfDay(hour: 21, minute: 30);
        when(
          () => storeRepository.getStoreClosingTime(storeNumber),
        ).thenAnswer((_) async => closingTime);
        when(() => storeRepository.isWithin15MinutesBeforeClosing(closingTime)).thenReturn(true);

        // Act
        final result = await service.validateStoreStatus(storeNumber);

        // Assert
        expect(result, isA<StoreClosingSoon>());
        expect((result as StoreClosingSoon).closingTime, closingTime.toHHmm());
      });

      test('店舗情報が取得できない場合はValidationError(storeNotFound)を返すこと', () async {
        // Arrange
        when(() => storeRepository.getStoreClosingTime(storeNumber)).thenAnswer((_) async => null);

        // Act
        final result = await service.validateStoreStatus(storeNumber);

        // Assert
        expect(result, isA<ValidationError>());
        expect((result as ValidationError).errorType, ValidationErrorType.storeNotFound);
        // 閉店時刻が取得できないため、営業中かどうかの判定は呼ばれない
        verifyNever(() => storeRepository.isWithin15MinutesBeforeClosing(any()));
      });

      test('リポジトリが例外をthrowした場合はValidationError(networkError)を返すこと', () async {
        // Arrange
        when(
          () => storeRepository.getStoreClosingTime(storeNumber),
        ).thenThrow(Exception('network error'));

        // Act
        final result = await service.validateStoreStatus(storeNumber);

        // Assert
        expect(result, isA<ValidationError>());
        expect((result as ValidationError).errorType, ValidationErrorType.networkError);
      });

      test('閉店間近の場合は、閉店までの残り分数を返すこと', () async {
        const closingTime = TimeOfDay(hour: 23, minute: 59);
        when(
          () => storeRepository.getStoreClosingTime(storeNumber),
        ).thenAnswer((_) async => closingTime);
        when(() => storeRepository.isWithin15MinutesBeforeClosing(closingTime)).thenReturn(true);

        // 実行の前後の時刻から、残り分数の取りうる範囲を求める
        int minutesLeft(DateTime now) => DateTime(
          now.year,
          now.month,
          now.day,
          23,
          59,
        ).difference(DateTime(now.year, now.month, now.day, now.hour, now.minute)).inMinutes;

        final before = DateTime.now();
        final result = await service.validateStoreStatus(storeNumber);
        final after = DateTime.now();
        if (before.day != after.day) {
          markTestSkipped('実行中に日付をまたいだため、残り分数の範囲を作れない');
          return;
        }

        expect(
          (result as StoreClosingSoon).minutesUntilClosing,
          inInclusiveRange(minutesLeft(after), minutesLeft(before)),
        );
      });

      test('取得で起きた Exception は、そのまま結果に持たせること', () async {
        final error = Exception('network error');
        when(() => storeRepository.getStoreClosingTime(storeNumber)).thenThrow(error);

        final result = await service.validateStoreStatus(storeNumber);

        expect((result as ValidationError).exception, same(error));
      });

      test('Exception でない失敗は、内容を保った Exception にすること', () async {
        when(() => storeRepository.getStoreClosingTime(storeNumber)).thenThrow(StateError('想定外'));

        final result = await service.validateStoreStatus(storeNumber);

        expect((result as ValidationError).exception.toString(), contains('想定外'));
      });
    });
  });
}
