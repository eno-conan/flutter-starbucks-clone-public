import 'dart:async';

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/services/crashlytics_user_sync_service.dart';

class MockSupabaseClient extends Mock implements SupabaseClient {}

class MockGoTrueClient extends Mock implements GoTrueClient {}

class MockFirebaseCrashlytics extends Mock implements FirebaseCrashlytics {}

void main() {
  Session sessionOf(String userId) => Session(
    accessToken: 'access-token',
    tokenType: 'bearer',
    user: User(
      id: userId,
      appMetadata: const <String, dynamic>{},
      userMetadata: const <String, dynamic>{},
      aud: 'authenticated',
      createdAt: '2026-01-01T00:00:00Z',
    ),
  );

  late MockSupabaseClient supabase;
  late MockGoTrueClient auth;
  late MockFirebaseCrashlytics crashlytics;
  late StreamController<AuthState> authEvents;
  late CrashlyticsUserSyncService service;

  void emit(AuthChangeEvent event, {String? userId = 'user-1'}) {
    authEvents.add(AuthState(event, userId == null ? null : sessionOf(userId)));
  }

  void expectIdentifierSet(String userId, {int times = 1}) {
    verify(() => crashlytics.setUserIdentifier(userId)).called(times);
  }

  setUp(() {
    supabase = MockSupabaseClient();
    auth = MockGoTrueClient();
    crashlytics = MockFirebaseCrashlytics();
    authEvents = StreamController<AuthState>.broadcast();

    when(() => supabase.auth).thenReturn(auth);
    when(() => auth.onAuthStateChange).thenAnswer((_) => authEvents.stream);
    when(() => crashlytics.setUserIdentifier(any())).thenAnswer((_) async {});
    when(() => crashlytics.setCustomKey(any(), any())).thenAnswer((_) async {});
    when(() => crashlytics.log(any())).thenAnswer((_) async {});

    service = CrashlyticsUserSyncService(supabase, crashlytics: crashlytics);
    addTearDown(() async {
      await service.dispose();
      await authEvents.close();
    });
  });

  group('CrashlyticsUserSyncService', () {
    group('識別子の設定', () {
      test('signedIn でユーザーIDと authenticated を設定すること', () async {
        service.start();

        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        expectIdentifierSet('user-1');
        verify(() => crashlytics.setCustomKey('auth_status', 'authenticated')).called(1);
      });

      test('initialSession（セッションあり）でユーザーIDと authenticated を設定すること', () async {
        service.start();

        emit(AuthChangeEvent.initialSession);
        await pumpEventQueue();

        expectIdentifierSet('user-1');
        verify(() => crashlytics.setCustomKey('auth_status', 'authenticated')).called(1);
      });

      test('ログイン手段によらず、signedIn イベントだけで設定されること', () async {
        // メール・Google OAuth・パスキーはいずれも gotrue が signedIn として通知する
        // （gotrue_passkey_api.dart / gotrue_client.dart）。
        // 手段ごとの分岐を持たないことの代表として 1 ケースで確かめる
        service.start();

        emit(AuthChangeEvent.signedIn, userId: 'passkey-user');
        await pumpEventQueue();

        expectIdentifierSet('passkey-user');
      });
    });

    group('識別子の消去', () {
      test('initialSession（セッションなし）で識別子を消し unauthenticated にすること', () async {
        service.start();

        emit(AuthChangeEvent.initialSession, userId: null);
        await pumpEventQueue();

        expectIdentifierSet('');
        verify(() => crashlytics.setCustomKey('auth_status', 'unauthenticated')).called(1);
      });

      test('signedOut で識別子を消し unauthenticated にすること', () async {
        service.start();

        emit(AuthChangeEvent.signedIn);
        emit(AuthChangeEvent.signedOut, userId: null);
        await pumpEventQueue();

        expectIdentifierSet('');
        verify(() => crashlytics.setCustomKey('auth_status', 'unauthenticated')).called(1);
      });

      test('userDeleted で識別子を消し unauthenticated にすること', () async {
        service.start();

        emit(AuthChangeEvent.signedIn);
        emit(AuthChangeEvent.userDeleted, userId: null);
        await pumpEventQueue();

        expectIdentifierSet('');
        verify(() => crashlytics.setCustomKey('auth_status', 'unauthenticated')).called(1);
      });

      test('signedIn でもセッションが null なら識別子を消すこと（前のUUIDを残さない側に倒す）', () async {
        // 実際の signedIn には必ずセッションがあるため通常は起きない。
        // 迷ったときは、前の利用者のUUIDを残さない消去側に倒す
        service.start();

        emit(AuthChangeEvent.signedIn);
        emit(AuthChangeEvent.signedIn, userId: null);
        await pumpEventQueue();

        expectIdentifierSet('');
        verify(() => crashlytics.setCustomKey('auth_status', 'unauthenticated')).called(1);
      });
    });

    group('反応しないイベント', () {
      test('tokenRefreshed と userUpdated では何も呼ばないこと', () async {
        service.start();

        emit(AuthChangeEvent.tokenRefreshed);
        emit(AuthChangeEvent.userUpdated);
        await pumpEventQueue();

        verifyNever(() => crashlytics.setUserIdentifier(any()));
        verifyNever(() => crashlytics.setCustomKey(any(), any()));
        verifyNever(() => crashlytics.log(any()));
      });

      test('passwordRecovery と mfaChallengeVerified では何も呼ばないこと', () async {
        service.start();

        emit(AuthChangeEvent.passwordRecovery);
        emit(AuthChangeEvent.mfaChallengeVerified);
        await pumpEventQueue();

        verifyNever(() => crashlytics.setUserIdentifier(any()));
        verifyNever(() => crashlytics.setCustomKey(any(), any()));
        verifyNever(() => crashlytics.log(any()));
      });
    });

    group('重複の扱い', () {
      test('同じIDの signedIn を 2 回受けても設定は 1 回だけであること', () async {
        service.start();

        emit(AuthChangeEvent.signedIn);
        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        expectIdentifierSet('user-1');
      });

      test('initialSession の後に同じIDの signedIn を受けても設定は 1 回だけであること', () async {
        service.start();

        emit(AuthChangeEvent.initialSession);
        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        expectIdentifierSet('user-1');
      });

      test('すでに消した状態での再クリアは読み飛ばすこと', () async {
        service.start();

        emit(AuthChangeEvent.initialSession, userId: null);
        emit(AuthChangeEvent.signedOut, userId: null);
        await pumpEventQueue();

        expectIdentifierSet('');
      });

      test('signedOut の後の同じIDの signedIn では設定し直すこと', () async {
        service.start();

        emit(AuthChangeEvent.signedIn);
        emit(AuthChangeEvent.signedOut, userId: null);
        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        expectIdentifierSet('user-1', times: 2);
      });

      test('別IDの signedIn では新しいIDを設定すること', () async {
        service.start();

        emit(AuthChangeEvent.signedIn);
        emit(AuthChangeEvent.signedIn, userId: 'user-2');
        await pumpEventQueue();

        expectIdentifierSet('user-1');
        expectIdentifierSet('user-2');
      });
    });

    group('例外', () {
      test('setUserIdentifier が例外を投げても漏らさず、その後のイベントも反映すること', () async {
        when(() => crashlytics.setUserIdentifier('user-1')).thenThrow(Exception('boom'));
        service.start();

        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();
        emit(AuthChangeEvent.signedIn, userId: 'user-2');
        await pumpEventQueue();

        expectIdentifierSet('user-2');
      });

      test('setCustomKey だけが失敗したあと、同じIDの signedIn で再試行すること', () async {
        // 失敗を「反映済み」と記録すると、実際の値とずれたまま読み飛ばされる
        when(
          () => crashlytics.setCustomKey('auth_status', 'authenticated'),
        ).thenThrow(Exception('boom'));
        service.start();

        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();
        when(() => crashlytics.setCustomKey(any(), any())).thenAnswer((_) async {});
        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        expectIdentifierSet('user-1', times: 2);
        verify(() => crashlytics.log('User signed in')).called(1);
      });

      test('別IDの設定が途中で失敗したあと、元のIDの signedIn でも設定し直すこと', () async {
        service.start();
        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        when(
          () => crashlytics.setCustomKey('auth_status', 'authenticated'),
        ).thenThrow(Exception('boom'));
        emit(AuthChangeEvent.signedIn, userId: 'user-2');
        await pumpEventQueue();
        when(() => crashlytics.setCustomKey(any(), any())).thenAnswer((_) async {});
        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        // user-2 が残ったままにならないよう、user-1 を再設定する
        expectIdentifierSet('user-1', times: 2);
      });

      test('消した状態から設定が途中で失敗したあと、signedOut で消し直すこと', () async {
        // 消した状態（null）で同期済み → user-1 の設定が setCustomKey で失敗
        // → 識別子には user-1 が残る。記録が null のままだと次の消去が読み飛ばされる
        service.start();
        emit(AuthChangeEvent.initialSession, userId: null);
        await pumpEventQueue();

        when(
          () => crashlytics.setCustomKey('auth_status', 'authenticated'),
        ).thenThrow(Exception('boom'));
        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();
        when(() => crashlytics.setCustomKey(any(), any())).thenAnswer((_) async {});
        emit(AuthChangeEvent.signedOut, userId: null);
        await pumpEventQueue();

        expectIdentifierSet('', times: 2);
      });

      test('消去が途中で失敗したあと、同じIDの signedIn で設定し直すこと', () async {
        // user-1 の状態で消去が setCustomKey で失敗 → 識別子は '' になっている。
        // 記録が user-1 のままだと次の signedIn(user-1) が読み飛ばされる
        service.start();
        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        when(
          () => crashlytics.setCustomKey('auth_status', 'unauthenticated'),
        ).thenThrow(Exception('boom'));
        emit(AuthChangeEvent.signedOut, userId: null);
        await pumpEventQueue();
        when(() => crashlytics.setCustomKey(any(), any())).thenAnswer((_) async {});
        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        expectIdentifierSet('user-1', times: 2);
      });
    });

    group('start / dispose', () {
      test('start を 2 回呼んでも購読は 1 つであること', () async {
        service
          ..start()
          ..start();

        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        verify(() => auth.onAuthStateChange).called(1);
        expectIdentifierSet('user-1');
      });

      test('dispose 後はイベントを流しても呼ばれないこと', () async {
        service.start();
        await service.dispose();

        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        verifyNever(() => crashlytics.setUserIdentifier(any()));
      });
    });
  });
}
