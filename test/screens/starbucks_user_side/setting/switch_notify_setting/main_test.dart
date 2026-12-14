import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/user_fcm_token.dart';
import 'package:testingapp/core/services/device/device_id_service.dart';
import 'package:testingapp/data/repository/user_fcm_tokens.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/provider/supabase_client_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/setting/switch_notify_setting/main.dart';

import '../../../../helpers/tier1_screen.dart';

class _MockUserFcmTokenRepository extends Mock implements UserFcmTokenRepository {}

class _MockDeviceIdService extends Mock implements DeviceIdService {}

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

class _MockUser extends Mock implements User {}

void main() {
  const userId = 'user-1';
  const deviceId = 'device-A';

  late _MockUserFcmTokenRepository repository;

  setUp(() {
    repository = _MockUserFcmTokenRepository();
    when(
      () => repository.updateNotificationStatus(
        userId: any(named: 'userId'),
        deviceId: any(named: 'deviceId'),
        status: any(named: 'status'),
      ),
    ).thenAnswer((_) async => true);
  });

  void stubStoredStatus(UserFcmToken? stored) {
    when(
      () => repository.getNotificationStatus(userId: userId, deviceId: deviceId),
    ).thenAnswer((_) async => stored);
  }

  Future<void> pumpSetting(WidgetTester tester) async {
    final supabase = _MockSupabaseClient();
    final goTrue = _MockGoTrueClient();
    final user = _MockUser();
    when(() => supabase.auth).thenReturn(goTrue);
    when(() => goTrue.currentUser).thenReturn(user);
    when(() => user.id).thenReturn(userId);

    final deviceIdService = _MockDeviceIdService();
    when(deviceIdService.getDeviceId).thenAnswer((_) async => deviceId);

    await pumpScreen(
      tester,
      const SwitchNotifySetting(),
      overrides: <Override>[
        supabaseClientProvider.overrideWithValue(supabase),
        userFcmTokenRepositoryProvider.overrideWithValue(repository),
        deviceIdServiceProvider.overrideWithValue(deviceIdService),
      ],
    );
    await tester.pumpAndSettle();
  }

  /// 画面を破棄する（保存は dispose で行われる）
  Future<void> leaveScreen(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  CupertinoSwitch findSwitch(WidgetTester tester) =>
      tester.widget<CupertinoSwitch>(find.byType(CupertinoSwitch));

  group('SwitchNotifySetting', () {
    testWidgets('この端末の通知設定を user_id と device_id で取得して表示すること', (tester) async {
      stubStoredStatus(UserFcmToken(isNotify: true));

      await pumpSetting(tester);

      verify(() => repository.getNotificationStatus(userId: userId, deviceId: deviceId)).called(1);
      expect(findSwitch(tester).value, isTrue);
    });

    testWidgets('スイッチを操作して画面を閉じると、この端末の行だけを更新すること', (tester) async {
      stubStoredStatus(UserFcmToken(isNotify: true));
      await pumpSetting(tester);

      await tester.tap(find.byType(CupertinoSwitch));
      await tester.pumpAndSettle();
      await leaveScreen(tester);

      verify(
        () =>
            repository.updateNotificationStatus(userId: userId, deviceId: deviceId, status: false),
      ).called(1);
    });

    testWidgets('スイッチを操作していなければ、画面を閉じても保存しないこと', (tester) async {
      stubStoredStatus(UserFcmToken(isNotify: true));
      await pumpSetting(tester);

      await leaveScreen(tester);

      verifyNever(
        () => repository.updateNotificationStatus(
          userId: any(named: 'userId'),
          deviceId: any(named: 'deviceId'),
          status: any(named: 'status'),
        ),
      );
    });

    testWidgets('通知設定の取得に失敗したら、画面の初期値で設定を上書きしないこと', (tester) async {
      when(
        () => repository.getNotificationStatus(userId: userId, deviceId: deviceId),
      ).thenThrow(Exception('取得失敗'));
      await pumpSetting(tester);

      expect(findSwitch(tester).onChanged, isNull, reason: '読み込めていないので操作させない');
      await leaveScreen(tester);

      verifyNever(
        () => repository.updateNotificationStatus(
          userId: any(named: 'userId'),
          deviceId: any(named: 'deviceId'),
          status: any(named: 'status'),
        ),
      );
    });

    testWidgets('この端末の行が無いときは、操作も保存もしないこと', (tester) async {
      stubStoredStatus(null);
      await pumpSetting(tester);

      expect(findSwitch(tester).onChanged, isNull);
      await leaveScreen(tester);

      verifyNever(
        () => repository.updateNotificationStatus(
          userId: any(named: 'userId'),
          deviceId: any(named: 'deviceId'),
          status: any(named: 'status'),
        ),
      );
    });
  });
}
