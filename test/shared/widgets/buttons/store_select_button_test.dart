import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/core/models/store_mobile_order.dart';
import 'package:testingapp/data/repository/store.dart';
import 'package:testingapp/provider/mobile_order_selected_store_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/shared/widgets/buttons/store_select_button.dart';

class _MockStoreRepository extends Mock implements StoreRepository {}

void main() {
  // 営業時間を 0:00〜23:59 にして、テストを実行する時刻に依存させない
  // （23:59 だけは営業時間外になり、押せない状態の見た目になる）。
  final store = StoreMobileOrder(
    storeNumber: '0001',
    storeName: 'テスト店',
    openingTime: const TimeOfDay(hour: 0, minute: 0),
    closingTime: const TimeOfDay(hour: 23, minute: 59),
  );

  Future<void> pumpButton(WidgetTester tester, {required bool isSelected}) async {
    final container = ProviderContainer(
      overrides: [storeRepositoryProvider.overrideWithValue(_MockStoreRepository())],
    );
    addTearDown(container.dispose);
    if (isSelected) {
      container.read(selectedStoreProvider.notifier).store = store;
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: StoreSelectButton(store: store, onPressed: () {}),
            ),
          ),
        ),
      ),
    );
  }

  group('StoreSelectButton', () {
    testWidgets('選択中のボタンの文字が、背景と4.5:1以上のコントラストで表示されること', (tester) async {
      // Arrange & Act: この店舗が選択済みの状態
      await pumpButton(tester, isSelected: true);

      // Assert
      expect(find.text('選択中'), findsOneWidget);
      await expectLater(
        tester,
        meetsGuideline(CustomMinimumContrastGuideline(finder: find.text('選択中'))),
      );
    });

    testWidgets('未選択のボタンの文字が、背景と4.5:1以上のコントラストで表示されること', (tester) async {
      // Arrange & Act
      await pumpButton(tester, isSelected: false);

      // Assert
      expect(find.text('選択する'), findsOneWidget);
      await expectLater(
        tester,
        meetsGuideline(CustomMinimumContrastGuideline(finder: find.text('選択する'))),
      );
    });
  });
}
