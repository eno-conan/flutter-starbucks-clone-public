import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/constants/supabase_rpcs.dart';
import 'package:testingapp/data/repository/star_aggregations_repository.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_user_side/star_reward_exchange/main.dart';
import 'package:testingapp/services/auth_service.dart';
import 'package:testingapp/services/home/star_points_cache_service.dart';

import '../../../helpers/tier1_screen.dart';
import '../../../helpers/ui_expect.dart';

/// Issue #1127: e チケット画面からは `extra` を渡さずに交換画面を開くため、
/// 保有スターが 0 と表示されていた。画面が自分で保有スターを取得することを確かめる。
///
/// 期待する挙動（Issue #1127）: 開き方（extra の有無）によらず、交換画面には
/// 現在の保有スターが表示される。`pumpScreen` は extra を渡さないので、
/// e チケット画面から開いた状態と同じになる。
///
/// フェイクは `starPointsCacheServiceProvider` で差し替える（sqflite に触れないため）。
class _MockStarPointsCacheService extends Mock implements StarPointsCacheService {}

class _MockStarAggregationsRepository extends Mock implements StarAggregationsRepository {}

class _MockAuthService extends Mock implements AuthService {}

void main() {
  late _MockStarPointsCacheService starPoints;

  setUp(() {
    starPoints = _MockStarPointsCacheService();
  });

  List<Override> overrides() => <Override>[
    starPointsCacheServiceProvider.overrideWithValue(starPoints),
  ];

  // 実引数でスタブする（名前付き引数の既定値の埋まり方に依存しないため）。
  When<Future<double>> stubGetPoints() => when(
    () => starPoints.getDataViaFunction(
      Rpcs.getTotalPointsWithExpirationFlagZero,
      isForceIgnoreCache: true,
    ),
  );

  group('スターリワード交換画面 - 保有スター', () {
    testWidgets('extra なしで開いても、取得した保有スターが表示されること', (tester) async {
      stubGetPoints().thenAnswer((_) async => 42.5);

      await pumpScreen(tester, const ExchangeStarReward(), overrides: overrides());
      await waitUntilGone(
        tester,
        find.byType(CircularProgressIndicator),
        reason: '保有スターの取得が解決し、ローディングが消えるのを待つ',
      );

      expectVisible(tester, find.text('42'), reason: '保有スターの整数部（42）が必要');
      expectVisible(tester, find.text('.5'), reason: '保有スターの小数部（.5）が必要');
      verify(
        () => starPoints.getDataViaFunction(
          Rpcs.getTotalPointsWithExpirationFlagZero,
          isForceIgnoreCache: true,
        ),
      ).called(1);
    });

    testWidgets('取得に失敗したとき、0 を表示せずエラーを表示すること', (tester) async {
      stubGetPoints().thenAnswer((_) async => throw Exception('network'));

      await pumpScreen(tester, const ExchangeStarReward(), overrides: overrides());
      await waitUntilGone(
        tester,
        find.byType(CircularProgressIndicator),
        reason: '取得の失敗が解決し、ローディングが消えるのを待つ',
      );

      expectVisible(tester, find.text('保有Starを取得できませんでした'), reason: '失敗を伝える表示が必要');
      expect(find.text('保有Star'), findsNothing, reason: '誤った 0 を保有スターとして出してはいけない');
    });

    testWidgets('失敗後に「再読み込み」を押すと、取得した保有スターが表示されること', (tester) async {
      var calls = 0;
      stubGetPoints().thenAnswer((_) async {
        calls++;
        if (calls == 1) {
          throw Exception('network');
        }
        return 30.0;
      });

      await pumpScreen(tester, const ExchangeStarReward(), overrides: overrides());
      await waitUntil(tester, find.text('再読み込み'), reason: '失敗後に再読み込みの導線が出るのを待つ');

      await tester.tap(find.text('再読み込み'));
      await waitUntilGone(tester, find.text('保有Starを取得できませんでした'), reason: '再取得の成功で失敗表示が消えるのを待つ');

      expectVisible(tester, find.text('30'), reason: '再取得した保有スターの整数部（30）が必要');
      expectVisible(tester, find.text('.0'), reason: '再取得した保有スターの小数部（.0）が必要');
    });
  });

  // Issue #1115: 交換の結果が利用者に伝わること。
  group('スターリワード交換画面 - 交換の実行', () {
    late _MockStarAggregationsRepository repository;
    late _MockAuthService auth;
    late List<double> balances;

    setUp(() {
      repository = _MockStarAggregationsRepository();
      auth = _MockAuthService();
      when(auth.getUserId).thenReturn('user-1');
      balances = <double>[100, 70];
      stubGetPoints().thenAnswer((_) async => balances.removeAt(0));
    });

    When<Future<void>> stubExchange() =>
        when(() => repository.useStarPoints(userId: 'user-1', exchangeItemId: 1, pointUsed: 30));

    final dialogExchange = find.descendant(
      of: find.byType(Dialog),
      matching: find.widgetWithText(FilledButton, '交換する'),
    );

    Future<void> openDialog(WidgetTester tester) async {
      await pumpScreen(
        tester,
        const ExchangeStarReward(),
        overrides: <Override>[
          ...overrides(),
          starAggregationsRepositoryProvider.overrideWithValue(repository),
          authServiceProvider.overrideWithValue(auth),
        ],
      );
      await waitUntil(tester, find.text('保有Star'), reason: '保有スターの表示を待つ');
      await tester.tap(find.widgetWithText(FilledButton, '交換する').first);
      await tester.pumpAndSettle();
    }

    testWidgets('成功すると、ダイアログを閉じて完了を知らせ、保有スターを取り直すこと', (tester) async {
      stubExchange().thenAnswer((_) async {});

      await openDialog(tester);
      await tester.tap(dialogExchange);
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
      expect(find.text('eTicketに交換しました'), findsOneWidget);
      expectVisible(tester, find.text('70'), reason: '交換後の保有スターが必要');
    });

    testWidgets('失敗すると、ダイアログを開いたままエラーを表示し、もう一度押せること', (tester) async {
      stubExchange().thenAnswer((_) async => throw Exception('network'));

      await openDialog(tester);
      await tester.tap(dialogExchange);
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(find.textContaining('交換できませんでした'), findsOneWidget);
      expect(tester.widget<FilledButton>(dialogExchange).onPressed, isNotNull);
      expect(find.text('eTicketに交換しました'), findsNothing);
    });

    testWidgets('処理中は、ボタンを無効にし、ダイアログの外を押しても閉じないこと', (tester) async {
      final completer = Completer<void>();
      stubExchange().thenAnswer((_) => completer.future);

      await openDialog(tester);
      await tester.tap(dialogExchange);
      await tester.pump();

      final buttons = find.descendant(of: find.byType(Dialog), matching: find.byType(FilledButton));
      expect(tester.widget<FilledButton>(buttons).onPressed, isNull);
      expect(
        tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'キャンセル')).onPressed,
        isNull,
      );
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(Dialog), findsOneWidget);

      completer.complete();
      await tester.pumpAndSettle();
      verify(
        () => repository.useStarPoints(userId: 'user-1', exchangeItemId: 1, pointUsed: 30),
      ).called(1);
    });
  });
}
