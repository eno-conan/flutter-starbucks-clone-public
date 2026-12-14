import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/constants/supabase_rpcs.dart';
import 'package:testingapp/data/repository/star_aggregations_repository.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_user_side/star_reward_exchange/main.dart';
import 'package:testingapp/services/auth_service.dart';
import 'package:testingapp/services/home/star_points_cache_service.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

class _MockStarPointsCacheService extends Mock implements StarPointsCacheService {}

class _MockStarAggregationsRepository extends Mock implements StarAggregationsRepository {}

class _MockAuthService extends Mock implements AuthService {}

/// 交換画面と確認ダイアログが、はみ出さないこと（#1397）。
void main() {
  // 表示が長くなる値（4 桁と小数）にする
  const double balance = 9999.5;

  Future<void> pumpExchange(WidgetTester tester, Size size) async {
    final points = _MockStarPointsCacheService();
    when(
      () => points.getDataViaFunction(
        Rpcs.getTotalPointsWithExpirationFlagZero,
        isForceIgnoreCache: true,
      ),
    ).thenAnswer((_) async => balance);
    final repository = _MockStarAggregationsRepository();
    when(
      () => repository.useStarPoints(userId: 'user-1', exchangeItemId: 1, pointUsed: 30),
    ).thenAnswer((_) async => throw Exception('network'));
    final auth = _MockAuthService();
    when(auth.getUserId).thenReturn('user-1');

    await pumpScreen(
      tester,
      const ExchangeStarReward(),
      size: size,
      overrides: [
        starPointsCacheServiceProvider.overrideWithValue(points),
        starAggregationsRepositoryProvider.overrideWithValue(repository),
        authServiceProvider.overrideWithValue(auth),
      ],
    );
    await tester.pumpAndSettle();
  }

  testLayoutMatrix('交換画面の一覧', pumpExchange);

  testLayoutMatrix('交換の確認ダイアログと、失敗の表示', (tester, size) async {
    await pumpExchange(tester, size);

    await tester.tap(find.widgetWithText(FilledButton, '交換する').first);
    await tester.pumpAndSettle();
    final dialogButton = find.descendant(
      of: find.byType(Dialog),
      matching: find.widgetWithText(FilledButton, '交換する'),
    );
    await tester.ensureVisible(dialogButton);
    await tester.tap(dialogButton);
    await tester.pumpAndSettle();

    expect(find.textContaining('交換できませんでした'), findsOneWidget);
  });
}
