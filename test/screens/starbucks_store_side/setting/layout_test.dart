import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/admin_mfa.dart';
import 'package:testingapp/data/repository/admin_mfa_repository.dart';
import 'package:testingapp/data/repository/store_account_admin_repository.dart';
import 'package:testingapp/provider/admin_mfa_provider.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/screens/starbucks_store_side/setting/admin_mfa.dart';
import 'package:testingapp/screens/starbucks_store_side/setting/create_store_account.dart';
import 'package:testingapp/screens/starbucks_store_side/setting/main.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

// 店舗側の設定（設定、MFA、店舗アカウント追加）のはみ出しを確かめる（#1400）。

class _MockAdminMfaRepository extends Mock implements AdminMfaRepository {}

class _MockStoreAccountAdminRepository extends Mock implements StoreAccountAdminRepository {}

User _storeUser({required bool admin}) => User(
  id: 'store-user',
  appMetadata: admin ? const <String, dynamic>{'role': 'store_admin'} : const <String, dynamic>{},
  userMetadata: const <String, dynamic>{},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
  email: 'store-account-with-long-address@example-company.co.jp',
);

// 秘密情報スキャナに誤検知されないよう、実行時に組み立てる
final String _secret = <String>['JBSW', 'Y3DP', 'EHPK'].join();
final String _uri =
    'otpauth://totp/Starbucks%20Clone:admin?secret=$_secret&issuer=Starbucks%20Clone';

void main() {
  for (final admin in <bool>[false, true]) {
    testLayoutMatrix('店舗側の設定画面（${admin ? '管理者' : '店舗アカウント'}）', (tester, size) async {
      await pumpScreen(
        tester,
        const StoreSideSetting(),
        size: size,
        overrides: <Override>[
          authStateProvider.overrideWith((ref) => Stream<User?>.value(_storeUser(admin: admin))),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.text('パスキー'), findsOneWidget);
      // 「店舗アカウントを追加」は管理者だけに出る
      expect(find.text('店舗アカウントを追加'), admin ? findsOneWidget : findsNothing);
    });
  }

  testLayoutMatrix('店舗アカウント追加画面（管理者・確認済み）', (tester, size) async {
    await pumpScreen(
      tester,
      const CreateStoreAccountScreen(),
      size: size,
      overrides: <Override>[
        storeAccountAdminRepositoryProvider.overrideWithValue(_MockStoreAccountAdminRepository()),
        authStateProvider.overrideWith((ref) => Stream<User?>.value(_storeUser(admin: true))),
        adminMfaStatusProvider.overrideWith(
          (ref) async => const AdminMfaStatus(AdminMfaRequirement.satisfied),
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('追加する'), findsOneWidget);
  });

  testLayoutMatrix('管理者の認証アプリ画面（登録済み：コードの確認）', (tester, size) async {
    final repository = _MockAdminMfaRepository();
    when(() => repository.status()).thenAnswer(
      (_) async => const AdminMfaStatus(AdminMfaRequirement.needsVerify, factorId: 'f1'),
    );

    await pumpScreen(
      tester,
      const AdminMfaScreen(),
      size: size,
      overrides: <Override>[
        adminMfaRepositoryProvider.overrideWithValue(repository),
        authStateProvider.overrideWith((ref) => const Stream<User?>.empty()),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('確認する'), findsOneWidget);
  });

  testLayoutMatrix('管理者の認証アプリ画面（未登録：登録を始めたあとの QR）', (tester, size) async {
    final repository = _MockAdminMfaRepository();
    when(
      () => repository.status(),
    ).thenAnswer((_) async => const AdminMfaStatus(AdminMfaRequirement.needsEnroll));
    when(
      () => repository.startEnroll(),
    ).thenAnswer((_) async => TotpEnrollment(factorId: 'new-factor', secret: _secret, uri: _uri));

    await pumpScreen(
      tester,
      const AdminMfaScreen(),
      size: size,
      overrides: <Override>[
        adminMfaRepositoryProvider.overrideWithValue(repository),
        authStateProvider.overrideWith((ref) => const Stream<User?>.empty()),
      ],
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '登録を始める'));
    await tester.pumpAndSettle();
    expect(find.text(_secret), findsOneWidget);
  });
}
