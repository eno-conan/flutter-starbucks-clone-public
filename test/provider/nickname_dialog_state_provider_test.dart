import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:testingapp/provider/nickname_dialog_state_provider.dart';

void main() {
  const userId = 'user-1';
  const prefsKey = 'nickname_dialog_dont_show_again_$userId';

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('NicknameDialogNotifier', () {
    test('初期値はhasShownInitDialog・dontShowAgain・isShowingともにfalseであること', () {
      // Arrange
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Act
      final result = container.read(nicknameDialogProvider);

      // Assert
      expect(result.hasShownInitDialog, isFalse);
      expect(result.dontShowAgain, isFalse);
      expect(result.isShowing, isFalse);
    });

    test('markInitDialogShownでhasShownInitDialogのみtrueになること', () {
      // Arrange
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Act
      container.read(nicknameDialogProvider.notifier).markInitDialogShown();

      // Assert
      final result = container.read(nicknameDialogProvider);
      expect(result.hasShownInitDialog, isTrue);
      expect(result.dontShowAgain, isFalse);
    });

    test('setDontShowAgainでdontShowAgainが更新され、端末に保存されること', () async {
      // Arrange
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Act
      await container.read(nicknameDialogProvider.notifier).setDontShowAgain(userId, value: true);

      // Assert
      expect(container.read(nicknameDialogProvider).dontShowAgain, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(prefsKey), isTrue);
    });

    test('アプリ再起動後もloadDontShowAgainで「次回から表示しない」が復元されること', () async {
      // Arrange: 前回の起動で保存済み。新しいContainerは再起動後のメモリ状態を表す
      SharedPreferences.setMockInitialValues(<String, Object>{prefsKey: true});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(nicknameDialogProvider).dontShowAgain, isFalse);

      // Act
      await container.read(nicknameDialogProvider.notifier).loadDontShowAgain(userId);

      // Assert
      expect(container.read(nicknameDialogProvider).dontShowAgain, isTrue);
    });

    test('保存がない場合、loadDontShowAgainはfalseのままであること', () async {
      // Arrange
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Act
      await container.read(nicknameDialogProvider.notifier).loadDontShowAgain(userId);

      // Assert
      expect(container.read(nicknameDialogProvider).dontShowAgain, isFalse);
    });

    test('別ユーザーの「次回から表示しない」は影響しないこと', () async {
      // Arrange: user-1 だけが保存済み
      SharedPreferences.setMockInitialValues(<String, Object>{prefsKey: true});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(nicknameDialogProvider.notifier);

      // Act: user-1 を読んだあと user-2 に切り替える
      await notifier.loadDontShowAgain(userId);
      await notifier.loadDontShowAgain('user-2');

      // Assert
      expect(container.read(nicknameDialogProvider).dontShowAgain, isFalse);
    });

    test('tryBeginShowingは1回目だけtrueを返し、finishShowingで再び表示できること', () {
      // Arrange
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(nicknameDialogProvider.notifier);

      // Act & Assert
      expect(notifier.tryBeginShowing(), isTrue);
      expect(container.read(nicknameDialogProvider).isShowing, isTrue);
      expect(notifier.tryBeginShowing(), isFalse); // 表示中は重ねて開かない

      notifier.finishShowing();
      expect(container.read(nicknameDialogProvider).isShowing, isFalse);
      expect(notifier.tryBeginShowing(), isTrue);
    });

    test('resetで状態が初期値に戻ること', () async {
      // Arrange
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(nicknameDialogProvider.notifier);
      notifier.markInitDialogShown();
      await notifier.setDontShowAgain(userId, value: true);
      notifier.tryBeginShowing();

      // Act
      notifier.reset();

      // Assert
      final result = container.read(nicknameDialogProvider);
      expect(result.hasShownInitDialog, isFalse);
      expect(result.dontShowAgain, isFalse);
      expect(result.isShowing, isFalse);
    });
  });

  group('NicknameDialogState.copyWith', () {
    test('引数を指定しない場合は同じ値のインスタンスを返すこと', () {
      // Arrange
      const original = NicknameDialogState(hasShownInitDialog: true, dontShowAgain: true);

      // Act
      final result = original.copyWith();

      // Assert
      expect(result.hasShownInitDialog, original.hasShownInitDialog);
      expect(result.dontShowAgain, original.dontShowAgain);
    });

    test('指定したフィールドのみが更新されること', () {
      // Arrange
      const original = NicknameDialogState();

      // Act
      final result = original.copyWith(dontShowAgain: true);

      // Assert
      expect(result.hasShownInitDialog, isFalse);
      expect(result.dontShowAgain, isTrue);
    });
  });
}
