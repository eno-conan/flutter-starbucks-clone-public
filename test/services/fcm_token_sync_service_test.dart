import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/services/fcm_token_sync_service.dart';
import 'package:testingapp/services/notification_permission_service.dart';

class MockSupabaseClient extends Mock implements SupabaseClient {}

class MockGoTrueClient extends Mock implements GoTrueClient {}

class MockNotificationPermissionService extends Mock implements NotificationPermissionService {}

void main() {
  final session = Session(
    accessToken: 'access-token',
    tokenType: 'bearer',
    user: const User(
      id: 'user-1',
      appMetadata: <String, dynamic>{},
      userMetadata: <String, dynamic>{},
      aud: 'authenticated',
      createdAt: '2026-01-01T00:00:00Z',
    ),
  );

  late MockSupabaseClient supabase;
  late MockGoTrueClient auth;
  late MockNotificationPermissionService notificationService;
  late StreamController<AuthState> authEvents;
  late StreamController<String> tokenRefreshes;
  late FcmTokenSyncService service;

  // 登録の依頼（= FCM トークンの登録）が何回走ったか
  void expectRegistrations(int times) {
    if (times == 0) {
      // mocktail の verify(...).called(0) は、1回も呼ばれていないと失敗するため verifyNever を使う
      verifyNever(() => notificationService.requestPermissionAfterLogin());
      return;
    }
    verify(() => notificationService.requestPermissionAfterLogin()).called(times);
  }

  void emit(AuthChangeEvent event) {
    authEvents.add(AuthState(event, session));
  }

  void emitWithoutSession(AuthChangeEvent event) {
    authEvents.add(AuthState(event, null));
  }

  setUp(() {
    supabase = MockSupabaseClient();
    auth = MockGoTrueClient();
    notificationService = MockNotificationPermissionService();
    authEvents = StreamController<AuthState>.broadcast();
    tokenRefreshes = StreamController<String>.broadcast();

    when(() => supabase.auth).thenReturn(auth);
    when(() => auth.onAuthStateChange).thenAnswer((_) => authEvents.stream);
    when(() => auth.currentSession).thenReturn(session);
    when(() => notificationService.requestPermissionAfterLogin()).thenAnswer((_) async {});

    service = FcmTokenSyncService(
      supabase,
      notificationService,
      tokenRefreshStream: tokenRefreshes.stream,
    );
    addTearDown(() async {
      await service.dispose();
      await authEvents.close();
      await tokenRefreshes.close();
    });
  });

  group('FcmTokenSyncService', () {
    group('認証状態の監視', () {
      test('signedIn（セッションあり）で登録を依頼すること', () async {
        service.start();

        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        expectRegistrations(1);
      });

      test('initialSession（アプリ起動時のセッション復元）でも登録を依頼すること', () async {
        service.start();

        emit(AuthChangeEvent.initialSession);
        await pumpEventQueue();

        expectRegistrations(1);
      });

      test('セッションが無い initialSession（未ログインの起動）では登録しないこと', () async {
        service.start();

        emitWithoutSession(AuthChangeEvent.initialSession);
        await pumpEventQueue();

        expectRegistrations(0);
      });

      for (final event in <AuthChangeEvent>[
        AuthChangeEvent.tokenRefreshed,
        AuthChangeEvent.signedOut,
        AuthChangeEvent.userUpdated,
        AuthChangeEvent.passwordRecovery,
      ]) {
        test('${event.name} では登録しないこと', () async {
          service.start();

          emit(event);
          await pumpEventQueue();

          expectRegistrations(0);
        });
      }

      test('イベントを受けた時点でセッションが無ければ、登録を依頼しないこと', () async {
        when(() => auth.currentSession).thenReturn(null);
        service.start();

        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        expectRegistrations(0);
      });
    });

    group('トークン更新の監視', () {
      test('トークンが更新されたら登録を依頼すること', () async {
        service.start();

        tokenRefreshes.add('new-token');
        await pumpEventQueue();

        expectRegistrations(1);
      });

      test('トークンが更新されても、ログインしていなければ登録を依頼しないこと', () async {
        when(() => auth.currentSession).thenReturn(null);
        service.start();

        tokenRefreshes.add('new-token');
        await pumpEventQueue();

        expectRegistrations(0);
      });
    });

    group('start / dispose', () {
      test('start() を2回呼んでも購読が増えず、1つのイベントにつき登録は1回であること', () async {
        service
          ..start()
          ..start();

        emit(AuthChangeEvent.signedIn);
        tokenRefreshes.add('new-token');
        await pumpEventQueue();

        // 認証イベント1回 + トークン更新1回 = 2回（購読が重複すれば4回になる）
        expectRegistrations(2);
      });

      test('dispose() のあとは、イベントが来ても登録しないこと', () async {
        service.start();
        await service.dispose();

        emit(AuthChangeEvent.signedIn);
        tokenRefreshes.add('new-token');
        await pumpEventQueue();

        expectRegistrations(0);
      });

      test('dispose() のあとに start() し直すと、再び監視できること', () async {
        service.start();
        await service.dispose();
        service.start();

        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        expectRegistrations(1);
      });
    });

    group('登録処理の実行', () {
      test('登録が失敗しても、次のイベントでは登録を依頼できること（キューが止まらない）', () async {
        var calls = 0;
        when(() => notificationService.requestPermissionAfterLogin()).thenAnswer((_) async {
          calls++;
          if (calls == 1) {
            throw StateError('登録に失敗');
          }
        });
        service.start();

        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();
        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();

        expect(calls, 2);
      });

      test('登録を直列に実行し、前の登録が終わるまで次を始めないこと', () async {
        final firstDone = Completer<void>();
        var calls = 0;
        when(() => notificationService.requestPermissionAfterLogin()).thenAnswer((_) {
          calls++;
          return calls == 1 ? firstDone.future : Future<void>.value();
        });
        service.start();

        // 1回目の登録が終わっていない間に、トークン更新が重なる
        emit(AuthChangeEvent.signedIn);
        await pumpEventQueue();
        tokenRefreshes.add('new-token');
        await pumpEventQueue();
        expect(calls, 1, reason: '1回目が終わるまで、2回目は始まらない');

        firstDone.complete();
        await pumpEventQueue();
        expect(calls, 2, reason: '1回目が終わったら、2回目が走る');
      });
    });
  });
}
