import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/services/device/device_id_service.dart';
import 'package:testingapp/data/repository/user_fcm_tokens.dart';
import 'package:testingapp/services/auth_service.dart';

class MockSupabaseClient extends Mock implements SupabaseClient {}

class MockGoTrueClient extends Mock implements GoTrueClient {}

class MockUserFcmTokenRepository extends Mock implements UserFcmTokenRepository {}

void main() {
  // purgeLegacyCredentials が扱うキー（旧 local_auth 方式）と、消してはいけないキー
  const legacyCredentialsKey = 'user_credentials';
  const legacyBiometricKey = 'biometric_enabled';
  const sessionKey = 'supabase_session';
  const deviceIdKey = 'device_id';

  const storage = FlutterSecureStorage();

  group('AuthService.purgeLegacyCredentials', () {
    test('旧方式のキー2つだけを削除し、supabase_session と device_id は残すこと', () async {
      // Arrange
      FlutterSecureStorage.setMockInitialValues(<String, String>{
        legacyCredentialsKey: '{"email":"a@example.com","password":"secret"}',
        legacyBiometricKey: 'true',
        sessionKey: '{"access_token":"token"}',
        deviceIdKey: 'device-1',
      });

      // Act
      await AuthService.purgeLegacyCredentials();

      // Assert
      final remaining = await storage.readAll();
      expect(remaining, <String, String>{
        sessionKey: '{"access_token":"token"}',
        deviceIdKey: 'device-1',
      });
    });

    test('旧方式のキーが無くても例外を出さず、ほかのキーを変えないこと', () async {
      // Arrange
      FlutterSecureStorage.setMockInitialValues(<String, String>{sessionKey: 'session'});

      // Act
      await AuthService.purgeLegacyCredentials();

      // Assert
      expect(await storage.readAll(), <String, String>{sessionKey: 'session'});
    });

    test('削除に失敗しても例外を呼び出し元へ出さないこと', () async {
      // Arrange: 変更不可のマップを渡し、delete が必ず失敗する状態にする
      FlutterSecureStorage.setMockInitialValues(
        Map<String, String>.unmodifiable(<String, String>{
          legacyCredentialsKey: 'secret',
          sessionKey: 'session',
        }),
      );

      // Act & Assert（アプリ起動を妨げない: 次回起動時に再試行される）
      await expectLater(AuthService.purgeLegacyCredentials(), completes);
      // 削除に本当に失敗していた（旧キーが残っている）ことも確かめる。
      // これが無いと、失敗が起きていないのに「例外が出ない」だけで通ってしまう
      expect(await storage.readAll(), containsPair(legacyCredentialsKey, 'secret'));
    });
  });

  group('AuthService.signOutWithEmailAndPassword', () {
    late MockSupabaseClient supabase;
    late MockGoTrueClient auth;
    late MockUserFcmTokenRepository repository;
    late AuthService service;

    final user = User(
      id: 'user-1',
      appMetadata: <String, dynamic>{},
      userMetadata: <String, dynamic>{},
      aud: 'authenticated',
      createdAt: '2026-10-31T00:00:00Z',
    );

    setUp(() {
      FlutterSecureStorage.setMockInitialValues(<String, String>{});
      supabase = MockSupabaseClient();
      auth = MockGoTrueClient();
      repository = MockUserFcmTokenRepository();
      when(() => supabase.auth).thenReturn(auth);
      when(() => auth.currentUser).thenReturn(user);
      when(() => auth.signOut()).thenAnswer((_) async {});
      when(() => repository.clearFcmToken(any(), any())).thenAnswer((_) async {});
      service = AuthService(supabase, repository);
    });

    test('サインアウトの前に、この端末の FCM トークンを空にすること（行は削除しない）', () async {
      // Arrange: テストでは端末IDが static に保持されるため、実装と同じ値を取り出して期待値にする
      final deviceId = await DeviceIdService().getDeviceId();

      // Act
      await service.signOutWithEmailAndPassword();

      // Assert: 空にしてからサインアウトする（サインアウト後は user_id が取れず、空にできない）
      verifyInOrder(<void Function()>[
        () => repository.clearFcmToken('user-1', deviceId),
        () => auth.signOut(),
      ]);
    });

    test('トークンを空にできなくても、サインアウト自体は続行すること', () async {
      // Arrange
      when(() => repository.clearFcmToken(any(), any())).thenThrow(Exception('network'));

      // Act
      await service.signOutWithEmailAndPassword();

      // Assert
      verify(() => auth.signOut()).called(1);
    });
  });
}
