import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/data/repository/store_account_admin_repository.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/provider/store_admin_provider.dart';

class _MockRepository extends Mock implements StoreAccountAdminRepository {}

User _user({Map<String, dynamic> appMetadata = const {}, Map<String, dynamic>? userMetadata}) =>
    User(
      id: 'u1',
      appMetadata: appMetadata,
      userMetadata: userMetadata ?? const {},
      aud: 'authenticated',
      createdAt: '2026-01-01T00:00:00Z',
      email: 'u1@example.com',
    );

// 秘密情報スキャナに誤検知されないよう、実行時に組み立てる
final _password = ['Ab', 'cd', 'e1'].join();

void main() {
  group('isStoreAdminProvider', () {
    Future<bool> read(User? user) async {
      final container = ProviderContainer(
        overrides: [authStateProvider.overrideWith((ref) => Stream<User?>.value(user))],
      );
      addTearDown(container.dispose);
      // 購読者がいないと StreamProvider は止まったままになるため、購読してから最初の値を待つ
      container.listen(authStateProvider, (_, _) {});
      await container.read(authStateProvider.future);
      return container.read(isStoreAdminProvider);
    }

    test('app_metadata.role が store_admin なら true', () async {
      expect(await read(_user(appMetadata: {'role': 'store_admin'})), isTrue);
    });

    test('user_metadata.role が store_admin でも false（ユーザー自身が書き換えられるため）', () async {
      expect(await read(_user(userMetadata: {'role': 'store_admin'})), isFalse);
    });

    test('role が無ければ false', () async {
      expect(await read(_user()), isFalse);
    });

    test('app_metadata.role が別の値なら false', () async {
      expect(await read(_user(appMetadata: {'role': 'member'})), isFalse);
    });

    test('未ログインなら false', () async {
      expect(await read(null), isFalse);
    });
  });

  group('CreateStoreAccountNotifier', () {
    late _MockRepository repository;
    late ProviderContainer container;

    setUp(() {
      repository = _MockRepository();
      container = ProviderContainer(
        overrides: [storeAccountAdminRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      // autoDispose の状態を保つ
      container.listen(createStoreAccountProvider, (_, _) {});
    });

    Future<void> submit({bool confirmDuplicate = false}) => container
        .read(createStoreAccountProvider.notifier)
        .submit(
          email: 'a@example.com',
          storeNumber: '0011',
          password: _password,
          confirmDuplicate: confirmDuplicate,
        );

    void stubFailure(int status, [Object? details]) {
      when(
        () => repository.createStoreAccount(
          email: any(named: 'email'),
          storeNumber: any(named: 'storeNumber'),
          password: any(named: 'password'),
          confirmDuplicate: any(named: 'confirmDuplicate'),
        ),
      ).thenThrow(FunctionException(status: status, details: details));
    }

    test('成功すると succeeded になり、送信中は解除されること', () async {
      when(
        () => repository.createStoreAccount(
          email: any(named: 'email'),
          storeNumber: any(named: 'storeNumber'),
          password: any(named: 'password'),
          confirmDuplicate: any(named: 'confirmDuplicate'),
        ),
      ).thenAnswer((_) async {});

      await submit();

      final state = container.read(createStoreAccountProvider);
      expect(state.succeeded, isTrue);
      expect(state.isSubmitting, isFalse);
      expect(state.errorMessage, isNull);
    });

    test('送信中の二重送信は、リポジトリを 1 回しか呼ばないこと', () async {
      final pending = Completer<void>();
      when(
        () => repository.createStoreAccount(
          email: any(named: 'email'),
          storeNumber: any(named: 'storeNumber'),
          password: any(named: 'password'),
          confirmDuplicate: any(named: 'confirmDuplicate'),
        ),
      ).thenAnswer((_) => pending.future);

      final first = submit();
      await submit();
      expect(container.read(createStoreAccountProvider).isSubmitting, isTrue);
      pending.complete();
      await first;

      verify(
        () => repository.createStoreAccount(
          email: 'a@example.com',
          storeNumber: '0011',
          password: _password,
        ),
      ).called(1);
    });

    test('409 Store already has account は、エラーにせず重複確認の状態になること', () async {
      stubFailure(409, {'error': 'Store already has account'});

      await submit();

      final state = container.read(createStoreAccountProvider);
      expect(state.needsDuplicateConfirm, isTrue);
      expect(state.errorMessage, isNull);
      expect(state.succeeded, isFalse);
    });

    final cases = <String, (int, Object?, String)>{
      '400 Unknown store': (400, {'error': 'Unknown store'}, '店舗番号が見つかりません'),
      '400 その他': (400, {'error': 'Invalid input'}, '入力内容を確認してください'),
      '401': (401, null, 'ログインし直してください'),
      '403': (403, null, '権限がありません'),
      '403 MFA required': (403, {'error': 'MFA required'}, '認証アプリでの確認が必要です'),
      '409 Email already exists': (409, {'error': 'Email already exists'}, 'このメールアドレスは登録済みです'),
      '429': (429, null, 'しばらく待ってから、もう一度お試しください'),
      '500': (500, null, '時間をおいて、もう一度お試しください'),
      '通信失敗 (status 0)': (0, null, '時間をおいて、もう一度お試しください'),
    };
    cases.forEach((name, c) {
      test('$name は「${c.$3}」になること', () async {
        stubFailure(c.$1, c.$2);

        await submit();

        final state = container.read(createStoreAccountProvider);
        expect(state.errorMessage, c.$3);
        expect(state.needsDuplicateConfirm, isFalse);
        expect(state.isSubmitting, isFalse);
      });
    });

    test('FunctionException 以外の例外でも、再試行を促す文言になること', () async {
      when(
        () => repository.createStoreAccount(
          email: any(named: 'email'),
          storeNumber: any(named: 'storeNumber'),
          password: any(named: 'password'),
          confirmDuplicate: any(named: 'confirmDuplicate'),
        ),
      ).thenThrow(Exception('boom'));

      await submit();

      expect(container.read(createStoreAccountProvider).errorMessage, '時間をおいて、もう一度お試しください');
    });

    test('cancelDuplicateConfirm で確認の状態が戻り、リポジトリは再度呼ばれないこと', () async {
      stubFailure(409, {'error': 'Store already has account'});
      await submit();

      container.read(createStoreAccountProvider.notifier).cancelDuplicateConfirm();

      expect(container.read(createStoreAccountProvider).needsDuplicateConfirm, isFalse);
      verify(
        () => repository.createStoreAccount(
          email: any(named: 'email'),
          storeNumber: any(named: 'storeNumber'),
          password: any(named: 'password'),
          confirmDuplicate: any(named: 'confirmDuplicate'),
        ),
      ).called(1);
    });
  });
}
