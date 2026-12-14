import 'package:flutter_riverpod/misc.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/constants/supabase_rpcs.dart';
import 'package:testingapp/core/models/purchase_history.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_user_side/rewards/components/member_status_screen.dart';
import 'package:testingapp/screens/starbucks_user_side/rewards/history/star_history_screen.dart';
import 'package:testingapp/screens/starbucks_user_side/rewards/rewards_screen.dart';
import 'package:testingapp/services/home/star_aggregations_cache_service.dart';
import 'package:testingapp/services/home/star_points_cache_service.dart';
import 'package:testingapp/services/rewards/star_history_service.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

// リワード（スターリワード、会員ステータス、Star 履歴）のはみ出しを確かめる（#1400）。

class _MockStarPointsCacheService extends Mock implements StarPointsCacheService {}

class _MockStarAggregationsCacheService extends Mock implements StarAggregationsCacheService {}

class _MockStarHistoryService extends Mock
    implements StarRewardExpirationDateRetainedStarsHistoriesService {}

void main() {
  testLayoutMatrix('スターリワード画面', (tester, size) async {
    final starPoints = _MockStarPointsCacheService();
    final starAggregations = _MockStarAggregationsCacheService();
    when(
      () => starPoints.getDataViaFunction(
        Rpcs.getTotalPointsWithExpirationFlagZero,
        isForceIgnoreCache: true,
      ),
    ).thenAnswer((_) async => 1234.5);
    when(() => starAggregations.getStarAggregations()).thenAnswer(
      (_) async => <Map<String, dynamic>>[
        <String, dynamic>{'total_points': 1234.5, 'expiration_datetime': '2026-09-01T00:00:00'},
      ],
    );

    await pumpScreen(
      tester,
      const Rewards(),
      size: size,
      overrides: <Override>[
        starPointsCacheServiceProvider.overrideWithValue(starPoints),
        starAggregationsCacheServiceProvider.overrideWithValue(starAggregations),
      ],
    );
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('会員ステータス画面', (tester, size) async {
    await pumpScreen(tester, const StarRewardMemberStatus(), size: size);
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('Star 履歴画面（店舗名が長い履歴つき）', (tester, size) async {
    final service = _MockStarHistoryService();
    when(() => service.getPurchaseHistory()).thenAnswer(
      (_) async => <MonthlyPurchaseHistory>[
        MonthlyPurchaseHistory(
          month: DateTime(2026, 11),
          purchases: <PurchaseHistory>[
            PurchaseHistory(
              id: '1',
              productName: 'カフェラテ',
              price: 550,
              starPoints: 1234.5,
              storeName: 'スターバックス コーヒー 東京ミッドタウン日比谷店',
              cardNumber: '****-****-****-1234',
              purchaseDateTime: DateTime(2026, 11, 23),
            ),
          ],
        ),
      ],
    );

    await pumpScreen(
      tester,
      const StarRewardExpirationDateRetainedStarsHistories(),
      size: size,
      overrides: <Override>[starHistoryServiceProvider.overrideWithValue(service)],
    );
    await tester.pumpAndSettle();
  });
}
