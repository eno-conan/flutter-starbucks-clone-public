import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/data/repository/star_acquisition_repository.dart';
import 'package:testingapp/services/mobile_order_pay/star_acquisition_service.dart';

class MockSupabaseClient extends Mock implements SupabaseClient {}

class MockGoTrueClient extends Mock implements GoTrueClient {}

class MockUser extends Mock implements User {}

class MockStarAcquisitionRepository extends Mock implements StarAcquisitionRepository {}

void main() {
  group('StarAcquisitionService', () {
    late MockSupabaseClient supabaseClient;
    late MockGoTrueClient goTrueClient;
    late MockStarAcquisitionRepository repository;
    late StarAcquisitionService service;

    setUp(() {
      supabaseClient = MockSupabaseClient();
      goTrueClient = MockGoTrueClient();
      repository = MockStarAcquisitionRepository();
      service = StarAcquisitionService(supabaseClient, repository);

      when(() => supabaseClient.auth).thenReturn(goTrueClient);
    });

    group('insertStarAcquisition', () {
      test('未ログインの場合は例外をthrowしリポジトリを呼ばないこと', () async {
        // Arrange
        when(() => goTrueClient.currentUser).thenReturn(null);

        // Act & Assert
        await expectLater(
          () => service.insertStarAcquisition(orderId: 'order-1'),
          throwsA(isA<Exception>()),
        );
        verifyNever(
          () => repository.insertStarAcquisition(
            userId: any(named: 'userId'),
            orderId: any(named: 'orderId'),
          ),
        );
      });

      test('ユーザーIDと注文IDだけをリポジトリに渡すこと（スター数はサーバーが計算する）', () async {
        // Arrange
        final user = MockUser();
        when(() => user.id).thenReturn('user-1');
        when(() => goTrueClient.currentUser).thenReturn(user);
        when(
          () => repository.insertStarAcquisition(userId: 'user-1', orderId: 'order-1'),
        ).thenAnswer((_) async {});

        // Act
        await service.insertStarAcquisition(orderId: 'order-1');

        // Assert
        verify(
          () => repository.insertStarAcquisition(userId: 'user-1', orderId: 'order-1'),
        ).called(1);
      });

      test('リポジトリが例外をthrowした場合は例外をラップしてthrowすること', () async {
        // Arrange
        final user = MockUser();
        when(() => user.id).thenReturn('user-1');
        when(() => goTrueClient.currentUser).thenReturn(user);
        when(
          () => repository.insertStarAcquisition(
            userId: any(named: 'userId'),
            orderId: any(named: 'orderId'),
          ),
        ).thenThrow(Exception('db error'));

        // Act & Assert
        await expectLater(
          () => service.insertStarAcquisition(orderId: 'order-1'),
          throwsA(isA<Exception>()),
        );
      });
    });

    group('getStarAcquisitionsByUserId', () {
      test('リポジトリから取得した履歴をそのまま返すこと', () async {
        // Arrange
        final history = [
          {'id': 1, 'acquired_points': 9.0},
        ];
        when(() => repository.getByUserId('user-1')).thenAnswer((_) async => history);

        // Act
        final result = await service.getStarAcquisitionsByUserId('user-1');

        // Assert
        expect(result, history);
      });

      test('リポジトリが例外をthrowした場合は例外をラップしてthrowすること', () async {
        // Arrange
        when(() => repository.getByUserId('user-1')).thenThrow(Exception('db error'));

        // Act & Assert
        await expectLater(
          () => service.getStarAcquisitionsByUserId('user-1'),
          throwsA(isA<Exception>()),
        );
      });
    });
  });
}
