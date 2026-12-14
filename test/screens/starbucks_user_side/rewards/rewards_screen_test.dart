import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/constants/supabase_rpcs.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_user_side/rewards/rewards_screen.dart';
import 'package:testingapp/services/home/star_aggregations_cache_service.dart';
import 'package:testingapp/services/home/star_points_cache_service.dart';

import '../../../helpers/tier1_screen.dart';
import '../../../helpers/ui_expect.dart';

/// integration_test/rewards_screen_cases.dart から降格（Issue #934 ステップ4）。
///
/// ## フェイクの当て方
///
/// 差し替えは `supabaseClientProvider` ではなく、画面が実際に読む
/// `starPointsCacheServiceProvider` / `starAggregationsCacheServiceProvider` で行う。
/// この 2 つのキャッシュサービスは Supabase だけでなく sqflite（`DatabaseHelper.instance`）にも
/// 到達するため、SupabaseClient だけを差し替えてもプラットフォームチャネルで落ちる。
///
/// `Mock implements` はコンストラクタを走らせないので、sqflite にも触れない。
class _MockStarPointsCacheService extends Mock implements StarPointsCacheService {}

class _MockStarAggregationsCacheService extends Mock implements StarAggregationsCacheService {}

void main() {
  late _MockStarPointsCacheService starPoints;
  late _MockStarAggregationsCacheService starAggregations;

  // 星集計データ 1 件分。実際の RPC が返す形（total_points / expiration_datetime）に合わせる。
  Map<String, dynamic> aggregation(num points, String expiration) => <String, dynamic>{
    'total_points': points,
    'expiration_datetime': expiration,
  };

  setUp(() {
    starPoints = _MockStarPointsCacheService();
    starAggregations = _MockStarAggregationsCacheService();

    // any() ではなく実引数でスタブする。名前付き引数の既定値の埋まり方に依存しないため。
    when(
      () => starPoints.getDataViaFunction(
        Rpcs.getTotalPointsWithExpirationFlagZero,
        isForceIgnoreCache: true,
      ),
    ).thenAnswer((_) async => 12.5);
  });

  List<Override> overrides() => <Override>[
    starPointsCacheServiceProvider.overrideWithValue(starPoints),
    starAggregationsCacheServiceProvider.overrideWithValue(starAggregations),
  ];

  group('スターリワード画面 - 表示内容', () {
    testWidgets('ヘッダーと各セクションが表示されること', (tester) async {
      when(
        () => starAggregations.getStarAggregations(),
      ).thenAnswer((_) async => <Map<String, dynamic>>[aggregation(12.5, '2026-09-01T00:00:00')]);

      await pumpScreen(tester, const Rewards(), overrides: overrides());
      await waitUntilGone(
        tester,
        find.byType(CircularProgressIndicator),
        reason: '星集計データの取得が解決し、ローディングが消えるのを待つ',
      );

      expectVisible(tester, find.text('Rewards'), reason: 'Rewardsヘッダーが見つかりません');
      expectVisible(tester, find.text('ご利用ガイド'), reason: 'AppBarのご利用ガイド導線が必要');
      expectVisible(tester, find.text('お買い物60円(税込)あたり、starが1つたまります。'), reason: 'star付与レートの説明が必要');
      expectVisible(tester, find.text('スターリワードに交換'), reason: '交換画面への導線が必要');
      expectVisible(tester, find.text('保有Starの有効期限'), reason: '有効期限セクションの見出しが必要');
      expectVisible(tester, find.text('会員ステータス'), reason: '会員ステータスセクションの見出しが必要');
    });

    testWidgets('取得した星集計データが行として表示されること', (tester) async {
      when(() => starAggregations.getStarAggregations()).thenAnswer(
        (_) async => <Map<String, dynamic>>[
          aggregation(12.5, '2026-09-01T00:00:00'),
          aggregation(3.0, '2026-10-01T00:00:00'),
        ],
      );

      await pumpScreen(tester, const Rewards(), overrides: overrides());
      await waitUntilGone(
        tester,
        find.byType(CircularProgressIndicator),
        reason: '星集計データの取得が解決し、行が描画されるのを待つ',
      );

      expectVisible(
        tester,
        find.text('Stars'),
        matcher: findsNWidgets(2),
        reason: '取得した2件がそれぞれ行として出るはず',
      );
      expectVisible(tester, find.text('2026/09/01'), reason: '有効期限が yyyy/MM/dd で整形されるはず');
      expectVisible(tester, find.text('2026/10/01'), reason: '2件目の有効期限も整形されるはず');
      expectVisible(
        tester,
        find.text('星集計データがありません'),
        matcher: findsNothing,
        reason: 'データがあるのに空表示が出ていたら取得結果を反映できていない',
      );
    });

    testWidgets('星集計データが空なら空である旨が表示されること', (tester) async {
      when(
        () => starAggregations.getStarAggregations(),
      ).thenAnswer((_) async => <Map<String, dynamic>>[]);

      await pumpScreen(tester, const Rewards(), overrides: overrides());
      await waitUntilGone(
        tester,
        find.byType(CircularProgressIndicator),
        reason: '空レスポンスの取得が解決し、空表示に切り替わるのを待つ',
      );

      expectVisible(tester, find.text('星集計データがありません'), reason: 'データが無いことが分かる表示が必要');

      expectVisible(
        tester,
        find.text('Stars'),
        matcher: findsNothing,
        reason: 'データが無いのに行が出ていたら描画条件が誤っている',
      );
    });
  });
}
