import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/services/device/device_id_service.dart';
import 'package:testingapp/data/repository/user_fcm_tokens.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/provider/supabase_client_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/setting/main.dart';
import 'package:testingapp/screens/starbucks_user_side/setting/passkey_setting/main.dart';
import 'package:testingapp/screens/starbucks_user_side/setting/switch_notify_setting/main.dart';
import 'package:testingapp/services/passkey_auth_service.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

// 設定（設定、通知、パスキー）のはみ出しを確かめる（#1400）。

class _MockPasskeyAuthService extends Mock implements PasskeyAuthService {}

class _MockUserFcmTokenRepository extends Mock implements UserFcmTokenRepository {}

class _MockDeviceIdService extends Mock implements DeviceIdService {}

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

class _MockUser extends Mock implements User {}

void main() {
  testLayoutMatrix('設定画面（ログイン済み・長いメールアドレス）', (tester, size) async {
    const user = User(
      id: 'user-1',
      appMetadata: <String, dynamic>{},
      userMetadata: <String, dynamic>{},
      aud: 'authenticated',
      createdAt: '2026-01-01T00:00:00Z',
      email: 'starbucks.clone.long.address.example@example-company.co.jp',
    );

    await pumpScreen(
      tester,
      const Setting(),
      size: size,
      overrides: <Override>[authStateProvider.overrideWith((ref) => Stream<User?>.value(user))],
    );
    await tester.pumpAndSettle();

    // 一覧の末尾（ログアウト）まで描画して、はみ出しを確かめる
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(find.text('ログアウト'), findsOneWidget);
  });

  testLayoutMatrix('設定画面（未ログイン）', (tester, size) async {
    await pumpScreen(
      tester,
      const Setting(),
      size: size,
      overrides: <Override>[authStateProvider.overrideWith((ref) => Stream<User?>.value(null))],
    );
    await tester.pumpAndSettle();
    expect(find.text('ライセンス'), findsOneWidget);
  });

  testLayoutMatrix('パスキー設定画面（パスキーが使える・0 件）', (tester, size) async {
    final service = _MockPasskeyAuthService();
    when(() => service.isAvailable()).thenAnswer((_) async => true);
    when(() => service.list()).thenAnswer((_) async => <Passkey>[]);

    await pumpScreen(
      tester,
      const PasskeySetting(),
      size: size,
      overrides: <Override>[passkeyAuthServiceProvider.overrideWithValue(service)],
    );
    await tester.pumpAndSettle();
    expect(find.text('この端末にパスキーを追加'), findsOneWidget);
  });

  testLayoutMatrix('パスキー設定画面（パスキーが使えない端末）', (tester, size) async {
    final service = _MockPasskeyAuthService();
    when(() => service.isAvailable()).thenAnswer((_) async => false);
    when(() => service.list()).thenAnswer((_) async => <Passkey>[]);

    await pumpScreen(
      tester,
      const PasskeySetting(),
      size: size,
      overrides: <Override>[passkeyAuthServiceProvider.overrideWithValue(service)],
    );
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('通知設定画面', (tester, size) async {
    final repository = _MockUserFcmTokenRepository();
    when(
      () => repository.getNotificationStatus(
        userId: any(named: 'userId'),
        deviceId: any(named: 'deviceId'),
      ),
    ).thenAnswer((_) async => null);
    final supabase = _MockSupabaseClient();
    final goTrue = _MockGoTrueClient();
    final user = _MockUser();
    when(() => supabase.auth).thenReturn(goTrue);
    when(() => goTrue.currentUser).thenReturn(user);
    when(() => user.id).thenReturn('user-1');
    final deviceIdService = _MockDeviceIdService();
    when(deviceIdService.getDeviceId).thenAnswer((_) async => 'device-A');

    await pumpScreen(
      tester,
      const SwitchNotifySetting(),
      size: size,
      overrides: <Override>[
        supabaseClientProvider.overrideWithValue(supabase),
        userFcmTokenRepositoryProvider.overrideWithValue(repository),
        deviceIdServiceProvider.overrideWithValue(deviceIdService),
      ],
    );
    await tester.pumpAndSettle();
  });
}
