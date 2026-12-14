import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/admin_mfa.dart';
import 'package:testingapp/data/repository/admin_mfa_repository.dart';
import 'package:testingapp/provider/admin_mfa_provider.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';

class _MockRepository extends Mock implements AdminMfaRepository {}

void main() {
  late _MockRepository repository;
  late ProviderContainer container;

  setUp(() {
    repository = _MockRepository();
    when(() => repository.status()).thenAnswer(
      (_) async => const AdminMfaStatus(AdminMfaRequirement.needsVerify, factorId: 'f1'),
    );
    container = ProviderContainer(
      overrides: [
        adminMfaRepositoryProvider.overrideWithValue(repository),
        authStateProvider.overrideWith((ref) => const Stream<User?>.empty()),
      ],
    );
    addTearDown(container.dispose);
    // autoDispose の Provider を、テストの間は保持する
    container.listen(adminMfaProvider, (previous, next) {});
    container.listen(adminMfaStatusProvider, (previous, next) {});
  });

  void stubVerify(Future<void> Function() answer) => when(
    () => repository.verify(
      factorId: any(named: 'factorId'),
      code: any(named: 'code'),
    ),
  ).thenAnswer((_) => answer());

  group('AdminMfaNotifier.verify', () {
    test('検証中の二重呼び出しは無視し、1 回だけ検証すること', () async {
      final completer = Completer<void>();
      stubVerify(() => completer.future);
      final notifier = container.read(adminMfaProvider.notifier);

      final first = notifier.verify(factorId: 'f1', code: '123456');
      await notifier.verify(factorId: 'f1', code: '123456');

      expect(container.read(adminMfaProvider).isSubmitting, isTrue);
      completer.complete();
      await first;

      verify(() => repository.verify(factorId: 'f1', code: '123456')).called(1);
      expect(container.read(adminMfaProvider).isSubmitting, isFalse);
    });

    test('コードが違うとき（AuthException）と、それ以外の失敗とで、文言が分かれること', () async {
      final notifier = container.read(adminMfaProvider.notifier);

      stubVerify(() async => throw const AuthException('invalid', code: 'mfa_verification_failed'));
      await notifier.verify(factorId: 'f1', code: '000000');
      expect(container.read(adminMfaProvider).errorMessage, contains('コードが正しくありません'));

      stubVerify(() async => throw Exception('network'));
      await notifier.verify(factorId: 'f1', code: '000000');
      expect(container.read(adminMfaProvider).errorMessage, '時間をおいて、もう一度お試しください');
    });

    test('成功すると、確認の状態を取り直し、エラーを消すこと', () async {
      stubVerify(() async {});
      await container.read(adminMfaStatusProvider.future);
      verify(() => repository.status()).called(1);

      await container.read(adminMfaProvider.notifier).verify(factorId: 'f1', code: '123456');
      await container.read(adminMfaStatusProvider.future);

      verify(() => repository.status()).called(1); // 取り直しの 1 回（初回の 1 回は上で数え済み）
      expect(container.read(adminMfaProvider).errorMessage, isNull);
    });
  });

  group('AdminMfaNotifier.startEnroll', () {
    test('成功すると登録中の因子を持ち、失敗すると文言を出して因子を持たないこと', () async {
      final notifier = container.read(adminMfaProvider.notifier);
      when(() => repository.startEnroll()).thenAnswer(
        (_) async => TotpEnrollment(
          factorId: 'new-factor',
          secret: ['JBSW', 'Y3DP'].join(),
          uri: 'otpauth://totp/x',
        ),
      );

      await notifier.startEnroll();
      expect(container.read(adminMfaProvider).enrollment?.factorId, 'new-factor');

      when(() => repository.startEnroll()).thenThrow(Exception('network'));
      await notifier.startEnroll();
      expect(container.read(adminMfaProvider).enrollment, isNull);
      expect(container.read(adminMfaProvider).errorMessage, '時間をおいて、もう一度お試しください');
    });
  });
}
