import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/availability.dart';
import 'package:passkeys/types.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/services/passkey_auth_service.dart';

class MockSupabaseClient extends Mock implements SupabaseClient {}

class MockGoTrueClient extends Mock implements GoTrueClient {}

class MockGoTruePasskeyApi extends Mock implements GoTruePasskeyApi {}

class MockPasskeyAuthenticator extends Mock implements PasskeyAuthenticator {}

class MockGetAvailability extends Mock implements GetAvailability {}

class FakeAuthenticateRequest extends Fake implements AuthenticateRequestType {}

void main() {
  late MockSupabaseClient supabase;
  late MockGoTrueClient auth;
  late MockGoTruePasskeyApi passkeyApi;
  late MockPasskeyAuthenticator authenticator;
  late PasskeyAuthService service;

  setUpAll(() {
    registerFallbackValue(FakeAuthenticateRequest());
  });

  setUp(() {
    supabase = MockSupabaseClient();
    auth = MockGoTrueClient();
    passkeyApi = MockGoTruePasskeyApi();
    authenticator = MockPasskeyAuthenticator();
    when(() => supabase.auth).thenReturn(auth);
    when(() => auth.passkey).thenReturn(passkeyApi);
    service = PasskeyAuthService(supabase, authenticator);
  });

  /// サインイン開始（サーバへのチャレンジ要求）で、指定の例外が起きる状態にする
  void failSignInWith(Object error) {
    when(
      () => passkeyApi.startAuthentication(captchaToken: any(named: 'captchaToken')),
    ).thenThrow(error);
  }

  group('PasskeyAuthService.signIn', () {
    test('サーバ検証・端末の認証・サーバ検証の順に呼び、成功すると例外を出さないこと', () async {
      // Arrange
      when(
        () => passkeyApi.startAuthentication(captchaToken: any(named: 'captchaToken')),
      ).thenAnswer(
        (_) async => PasskeyAuthenticationOptionsResponse(
          challengeId: 'challenge-1',
          options: <String, dynamic>{'challenge': 'Y2hhbGxlbmdl', 'rpId': 'example.com'},
          expiresAt: DateTime(2030),
        ),
      );
      when(() => authenticator.authenticate(any())).thenAnswer(
        (_) async => const AuthenticateResponseType(
          id: 'id',
          rawId: 'raw-id',
          clientDataJSON: 'client-data',
          authenticatorData: 'authenticator-data',
          signature: 'signature',
          userHandle: 'user-handle',
        ),
      );
      when(
        () => passkeyApi.verifyAuthentication(
          challengeId: any(named: 'challengeId'),
          credential: any(named: 'credential'),
        ),
      ).thenAnswer((_) async => AuthResponse());

      // Act
      await service.signIn();

      // Assert
      verifyInOrder(<void Function()>[
        () => passkeyApi.startAuthentication(captchaToken: any(named: 'captchaToken')),
        () => authenticator.authenticate(any()),
        () => passkeyApi.verifyAuthentication(
          challengeId: 'challenge-1',
          credential: any(named: 'credential'),
        ),
      ]);
    });

    test('ユーザーがキャンセルしたときは isCancelled が true で、表示する文言が空であること', () async {
      failSignInWith(PasskeyAuthCancelledException());

      await expectLater(
        service.signIn(),
        throwsA(
          isA<PasskeyException>()
              .having((e) => e.type, 'type', PasskeyFailureType.cancelled)
              .having((e) => e.isCancelled, 'isCancelled', isTrue)
              .having((e) => e.userMessage, 'userMessage', isEmpty),
        ),
      );
    });

    test('パスキーが無いときは、設計書 0001 の 3.7.3 の文言（メールでのログインを案内）を返すこと', () async {
      failSignInWith(NoCredentialsAvailableException());

      await expectLater(
        service.signIn(),
        throwsA(
          isA<PasskeyException>()
              .having((e) => e.type, 'type', PasskeyFailureType.noCredentials)
              .having((e) => e.isCancelled, 'isCancelled', isFalse)
              .having((e) => e.userMessage, 'userMessage', 'この端末にパスキーがありません。メールアドレスでログインしてください'),
        ),
      );
    });

    test('サーバ検証に失敗したときは、設計書 0001 の 3.7.3 の文言を返すこと', () async {
      failSignInWith(const AuthException('verification failed'));

      await expectLater(
        service.signIn(),
        throwsA(
          isA<PasskeyException>()
              .having((e) => e.type, 'type', PasskeyFailureType.server)
              .having((e) => e.userMessage, 'userMessage', 'パスキーでのログインに失敗しました'),
        ),
      );
    });

    test('ドメイン紐づけの不備では、メールアドレスでのログイン（フォールバック導線）を案内すること', () async {
      failSignInWith(DomainNotAssociatedException('assetlinks.json not found'));

      await expectLater(
        service.signIn(),
        throwsA(
          isA<PasskeyException>()
              .having((e) => e.type, 'type', PasskeyFailureType.notConfigured)
              .having((e) => e.userMessage, 'userMessage', contains('メールアドレスでログイン')),
        ),
      );
    });

    // 設計書に文言の定めが無い種別は、種別の変換と「画面に出せる文言があること」を確かめる
    final conversionCases = <String, ({Object error, PasskeyFailureType type})>{
      'DeviceNotSupportedException': (
        error: DeviceNotSupportedException(),
        type: PasskeyFailureType.unsupported,
      ),
      'PasskeyUnsupportedException': (
        error: PasskeyUnsupportedException(),
        type: PasskeyFailureType.unsupported,
      ),
      'ExcludeCredentialsCanNotBeRegisteredException': (
        error: ExcludeCredentialsCanNotBeRegisteredException(),
        type: PasskeyFailureType.alreadyRegistered,
      ),
      'MissingGoogleSignInException': (
        error: MissingGoogleSignInException(),
        type: PasskeyFailureType.osAccountRequired,
      ),
      'SyncAccountNotAvailableException': (
        error: SyncAccountNotAvailableException(),
        type: PasskeyFailureType.osAccountRequired,
      ),
      '想定外の例外': (error: Exception('unexpected'), type: PasskeyFailureType.unknown),
    };

    for (final entry in conversionCases.entries) {
      test('${entry.key} を ${entry.value.type.name} に変換し、表示できる文言を持つこと', () async {
        failSignInWith(entry.value.error);

        await expectLater(
          service.signIn(),
          throwsA(
            isA<PasskeyException>()
                .having((e) => e.type, 'type', entry.value.type)
                .having((e) => e.isCancelled, 'isCancelled', isFalse)
                .having((e) => e.userMessage, 'userMessage', isNotEmpty),
          ),
        );
      });
    }
  });

  group('PasskeyAuthService.register', () {
    test('未ログインのときはサーバへ問い合わせず、ログインを促す例外を出すこと', () async {
      when(() => auth.currentUser).thenReturn(null);

      await expectLater(
        service.register(friendlyName: 'テスト'),
        throwsA(
          isA<PasskeyException>()
              .having((e) => e.type, 'type', PasskeyFailureType.server)
              .having((e) => e.userMessage, 'userMessage', contains('ログイン')),
        ),
      );
      verifyNever(() => passkeyApi.startRegistration(friendlyName: any(named: 'friendlyName')));
    });

    test('ログイン済みでユーザーがキャンセルしたときは cancelled に変換すること', () async {
      when(() => auth.currentUser).thenReturn(
        const User(
          id: 'user-1',
          appMetadata: <String, dynamic>{},
          userMetadata: <String, dynamic>{},
          aud: 'authenticated',
          createdAt: '2026-01-01T00:00:00Z',
        ),
      );
      when(
        () => passkeyApi.startRegistration(friendlyName: any(named: 'friendlyName')),
      ).thenThrow(PasskeyAuthCancelledException());

      await expectLater(
        service.register(),
        throwsA(isA<PasskeyException>().having((e) => e.isCancelled, 'isCancelled', isTrue)),
      );
    });
  });

  group('PasskeyAuthService.list / delete', () {
    test('list は登録済みパスキーをそのまま返すこと', () async {
      final passkeys = <Passkey>[
        Passkey(id: 'passkey-1', friendlyName: '手元の端末', createdAt: DateTime(2026)),
      ];
      when(() => passkeyApi.list()).thenAnswer((_) async => passkeys);

      expect(await service.list(), passkeys);
    });

    test('list の失敗は、操作名を含む PasskeyException に変換すること', () async {
      when(() => passkeyApi.list()).thenThrow(const AuthException('server error'));

      await expectLater(
        service.list(),
        throwsA(
          isA<PasskeyException>()
              .having((e) => e.type, 'type', PasskeyFailureType.server)
              .having((e) => e.userMessage, 'userMessage', contains('一覧取得')),
        ),
      );
    });

    test('delete は指定した ID でサーバへ削除を依頼すること', () async {
      when(() => passkeyApi.delete(passkeyId: any(named: 'passkeyId'))).thenAnswer((_) async {});

      await service.delete('passkey-1');

      verify(() => passkeyApi.delete(passkeyId: 'passkey-1')).called(1);
    });

    test('delete の失敗は、操作名を含む PasskeyException に変換すること', () async {
      when(
        () => passkeyApi.delete(passkeyId: any(named: 'passkeyId')),
      ).thenThrow(const AuthException('server error'));

      await expectLater(
        service.delete('passkey-1'),
        throwsA(
          isA<PasskeyException>()
              .having((e) => e.type, 'type', PasskeyFailureType.server)
              .having((e) => e.userMessage, 'userMessage', contains('削除')),
        ),
      );
    });
  });

  group('PasskeyAuthService.isAvailable', () {
    late MockGetAvailability availability;

    setUp(() {
      availability = MockGetAvailability();
      when(() => authenticator.getAvailability()).thenReturn(availability);
    });

    // 実行中のプラットフォームを切り替えて確かめる（テスト後に必ず戻す）
    void runOn(TargetPlatform platform) {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    }

    AvailabilityTypeAndroid android({required bool supported}) => AvailabilityTypeAndroid(
      hasPasskeySupport: supported,
      isNative: true,
      isUserVerifyingPlatformAuthenticatorAvailable: supported,
    );

    AvailabilityTypeIOS ios({required bool supported}) =>
        AvailabilityTypeIOS(hasPasskeySupport: supported, isNative: true, hasBiometrics: supported);

    test('Android でパスキーに対応していれば true を返し、iOS 用の判定は呼ばないこと', () async {
      runOn(TargetPlatform.android);
      when(() => availability.android()).thenAnswer((_) async => android(supported: true));

      expect(await service.isAvailable(), isTrue);
      verifyNever(() => availability.iOS());
    });

    test('Android でパスキーに対応していなければ false を返すこと', () async {
      runOn(TargetPlatform.android);
      when(() => availability.android()).thenAnswer((_) async => android(supported: false));

      expect(await service.isAvailable(), isFalse);
    });

    test('iOS でパスキーに対応していれば true を返し、Android 用の判定は呼ばないこと', () async {
      runOn(TargetPlatform.iOS);
      when(() => availability.iOS()).thenAnswer((_) async => ios(supported: true));

      expect(await service.isAvailable(), isTrue);
      verifyNever(() => availability.android());
    });

    test('iOS でパスキーに対応していなければ false を返すこと', () async {
      runOn(TargetPlatform.iOS);
      when(() => availability.iOS()).thenAnswer((_) async => ios(supported: false));

      expect(await service.isAvailable(), isFalse);
    });

    test('iOS・Android 以外では、判定を呼ばずに false を返すこと', () async {
      runOn(TargetPlatform.linux);

      expect(await service.isAvailable(), isFalse);
      verifyNever(() => availability.android());
      verifyNever(() => availability.iOS());
    });

    test('判定自体が失敗したときは、使えないものとして false を返すこと（従来のログイン導線を残す）', () async {
      runOn(TargetPlatform.android);
      when(() => availability.android()).thenThrow(StateError('platform error'));

      expect(await service.isAvailable(), isFalse);
    });
  });
}
