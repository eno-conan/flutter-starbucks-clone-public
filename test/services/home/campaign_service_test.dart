import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/data/repository/campaign_repository.dart';
import 'package:testingapp/services/home/campaign_service.dart';

class MockSupabaseClient extends Mock implements SupabaseClient {}

class MockGoTrueClient extends Mock implements GoTrueClient {}

class MockUser extends Mock implements User {}

class MockCampaignRepository extends Mock implements CampaignRepository {}

void main() {
  const campaignName = 'september_campaign_2025';

  group('CampaignService', () {
    late MockSupabaseClient supabaseClient;
    late MockGoTrueClient goTrueClient;
    late MockCampaignRepository repository;
    late CampaignService service;

    setUp(() {
      supabaseClient = MockSupabaseClient();
      goTrueClient = MockGoTrueClient();
      repository = MockCampaignRepository();
      service = CampaignService(supabaseClient, repository);

      when(() => supabaseClient.auth).thenReturn(goTrueClient);
    });

    group('isCampaignActive', () {
      test('未ログインの場合はfalseを返しリポジトリを呼ばないこと', () async {
        // Arrange
        when(() => goTrueClient.currentUser).thenReturn(null);

        // Act
        final result = await service.isCampaignActive(campaignName);

        // Assert
        expect(result, isFalse);
        verifyNever(() => repository.getActiveCampaign(any()));
      });

      test('ログイン済みで期間内の場合はtrueを返しキャンペーン名で1回問い合わせること', () async {
        // Arrange
        when(() => goTrueClient.currentUser).thenReturn(MockUser());
        when(() => repository.getActiveCampaign(any())).thenAnswer(
          (_) async => {'start_date': '2000-01-01T00:00:00Z', 'end_date': '2999-12-31T00:00:00Z'},
        );

        // Act
        final result = await service.isCampaignActive(campaignName);

        // Assert
        expect(result, isTrue);
        verify(() => repository.getActiveCampaign(campaignName)).called(1);
      });

      test('期間が過去の場合はfalseを返すこと', () async {
        // Arrange
        when(() => goTrueClient.currentUser).thenReturn(MockUser());
        when(() => repository.getActiveCampaign(any())).thenAnswer(
          (_) async => {'start_date': '2000-01-01T00:00:00Z', 'end_date': '2000-12-31T00:00:00Z'},
        );

        // Act & Assert
        expect(await service.isCampaignActive(campaignName), isFalse);
      });

      test('期間が未来の場合はfalseを返すこと', () async {
        // Arrange
        when(() => goTrueClient.currentUser).thenReturn(MockUser());
        when(() => repository.getActiveCampaign(any())).thenAnswer(
          (_) async => {'start_date': '2998-01-01T00:00:00Z', 'end_date': '2999-12-31T00:00:00Z'},
        );

        // Act & Assert
        expect(await service.isCampaignActive(campaignName), isFalse);
      });

      test('キャンペーンが見つからない場合はfalseを返すこと', () async {
        // Arrange
        when(() => goTrueClient.currentUser).thenReturn(MockUser());
        when(() => repository.getActiveCampaign(any())).thenAnswer((_) async => null);

        // Act & Assert
        expect(await service.isCampaignActive(campaignName), isFalse);
      });

      test('リポジトリが例外を投げた場合はfalseを返すこと', () async {
        // Arrange
        when(() => goTrueClient.currentUser).thenReturn(MockUser());
        when(() => repository.getActiveCampaign(any())).thenThrow(
          const PostgrestException(message: 'permission denied for table', code: '42501'),
        );

        // Act & Assert
        expect(await service.isCampaignActive(campaignName), isFalse);
      });
    });
  });
}
