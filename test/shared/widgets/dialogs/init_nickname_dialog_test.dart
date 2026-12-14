import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/data/repository/nickname_repository.dart';
import 'package:testingapp/shared/widgets/dialogs/init_nickname_dialog.dart';

class MockNicknameRepository extends Mock implements NicknameRepository {}

class MockSupabaseClient extends Mock implements SupabaseClient {}

void main() {
  late MockNicknameRepository nicknameRepository;
  late MockSupabaseClient supabaseClient;
  late int dontShowAgainCallCount;
  late Future<void> closed;

  setUp(() {
    nicknameRepository = MockNicknameRepository();
    supabaseClient = MockSupabaseClient();
    dontShowAgainCallCount = 0;
  });

  Future<void> openDialog(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () {
              closed = showInitNickNameModal(
                context,
                onDontShowAgainChecked: () => dontShowAgainCallCount++,
                nicknameRepository: nicknameRepository,
                supabaseClient: supabaseClient,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  group('showInitNickNameModal', () {
    testWidgets('「次回から表示しない」にチェックして「登録せずに利用」で閉じるとコールバックが呼ばれること', (tester) async {
      // Arrange
      await openDialog(tester);

      // Act
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.tap(find.text('登録せずに利用'));
      await tester.pumpAndSettle();

      // Assert
      expect(dontShowAgainCallCount, 1);
    });

    testWidgets('チェック直後（100ms以内）にテキスト入力してもチェックが取り消されないこと', (tester) async {
      // Arrange
      await openDialog(tester);

      // Act: チェックを入れた直後に入力する
      await tester.tap(find.byType(Checkbox));
      await tester.enterText(find.byType(TextField), 'ABC');
      await tester.pumpAndSettle();
      await tester.tap(find.text('登録せずに利用'));
      await tester.pumpAndSettle();

      // Assert
      expect(dontShowAgainCallCount, 1);
    });

    testWidgets('チェックせずに閉じるとコールバックが呼ばれないこと', (tester) async {
      // Arrange
      await openDialog(tester);

      // Act
      await tester.tap(find.text('登録せずに利用'));
      await tester.pumpAndSettle();

      // Assert
      expect(dontShowAgainCallCount, 0);
    });

    testWidgets('ダイアログが閉じられると戻り値のFutureが完了すること', (tester) async {
      // Arrange
      await openDialog(tester);
      var isClosed = false;
      unawaited(closed.then((_) => isClosed = true));
      await tester.pump();
      expect(isClosed, isFalse);

      // Act
      await tester.tap(find.text('登録せずに利用'));
      await tester.pumpAndSettle();

      // Assert
      expect(isClosed, isTrue);
    });
  });
}
