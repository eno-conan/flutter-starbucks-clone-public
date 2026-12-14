import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_user_side/home/widgets/time_limited_widget.dart';
import 'package:testingapp/services/home/campaign_service.dart';

class _MockCampaignService extends Mock implements CampaignService {}

class _MockUser extends Mock implements User {}

User _user(String id) {
  final user = _MockUser();
  when(() => user.id).thenReturn(id);
  return user;
}

Widget _app(_MockCampaignService service, Stream<User?> authEvents) {
  return ProviderScope(
    overrides: [
      campaignServiceProvider.overrideWithValue(service),
      authStateProvider.overrideWith((ref) => authEvents),
    ],
    child: const MaterialApp(home: Scaffold(body: TimeLimitedWidget())),
  );
}

void main() {
  group('TimeLimitedWidget', () {
    late _MockCampaignService service;

    setUp(() {
      service = _MockCampaignService();
      when(() => service.isCampaignActive(any())).thenAnswer((_) async => true);
    });

    testWidgets('キャンペーン開催中は、見出し「Star Dash」が背景と読めるコントラストで表示されること', (tester) async {
      // Act
      await tester.pumpWidget(_app(service, Stream<User?>.value(_user('user-1'))));
      await tester.pumpAndSettle();

      // Assert: 18px の太字は大きい文字として 3:1 以上、それ以外の本文は 4.5:1 以上
      expect(find.text('Star Dash'), findsOneWidget);
      await expectLater(
        tester,
        meetsGuideline(
          CustomMinimumContrastGuideline(finder: find.text('Star Dash'), minimumRatio: 3.0),
        ),
      );
      await expectLater(
        tester,
        meetsGuideline(CustomMinimumContrastGuideline(finder: find.text('期間限定のスターダッシュキャンペーン開催中！'))),
      );
    });

    testWidgets('未ログインの場合は表示せず、キャンペーンを問い合わせないこと', (tester) async {
      // Act
      await tester.pumpWidget(_app(service, Stream<User?>.value(null)));
      await tester.pumpAndSettle();

      // Assert
      expect(find.text('Star Dash'), findsNothing);
      verifyNever(() => service.isCampaignActive(any()));
    });

    testWidgets('ログインした後に判定し直して表示すること', (tester) async {
      // Arrange
      final authEvents = StreamController<User?>();
      addTearDown(authEvents.close);
      await tester.pumpWidget(_app(service, authEvents.stream));

      // Act: 未ログインを流す
      authEvents.add(null);
      await tester.pumpAndSettle();

      // Assert: ログイン前は問い合わせない
      expect(find.text('Star Dash'), findsNothing);
      verifyNever(() => service.isCampaignActive(any()));

      // Act: ログインする
      authEvents.add(_user('user-1'));
      await tester.pumpAndSettle();

      // Assert
      verify(() => service.isCampaignActive('september_campaign_2025')).called(1);
      expect(find.text('Star Dash'), findsOneWidget);
    });

    testWidgets('同じユーザーの認証イベント（トークン更新）では再問い合わせしないこと', (tester) async {
      // Arrange
      final authEvents = StreamController<User?>();
      addTearDown(authEvents.close);
      await tester.pumpWidget(_app(service, authEvents.stream));
      authEvents.add(_user('user-1'));
      await tester.pumpAndSettle();

      // Act: 同じ ID の別インスタンスを流す
      authEvents.add(_user('user-1'));
      await tester.pumpAndSettle();

      // Assert
      verify(() => service.isCampaignActive(any())).called(1);
      expect(find.text('Star Dash'), findsOneWidget);
    });

    testWidgets('ログアウトしたら非表示になること', (tester) async {
      // Arrange
      final authEvents = StreamController<User?>();
      addTearDown(authEvents.close);
      await tester.pumpWidget(_app(service, authEvents.stream));
      authEvents.add(_user('user-1'));
      await tester.pumpAndSettle();
      expect(find.text('Star Dash'), findsOneWidget);

      // Act
      authEvents.add(null);
      await tester.pumpAndSettle();

      // Assert
      expect(find.text('Star Dash'), findsNothing);
    });
  });
}
