import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/services/logger_service.dart';
import 'notification_permission_service.dart';

/// FCMトークン登録を認証状態の変化に紐づけて一元管理するサービス
///
/// 以前は「ログイン画面のホーム遷移後」「OAuthコールバック後」「アプリ起動時」の
/// 3箇所で個別に登録していたため、新しいログイン手段を追加するたびに
/// 登録処理を書き足す必要があり、書き漏らすとプッシュ通知が届かなくなっていた。
///
/// このサービスは `onAuthStateChange` を唯一の起点にすることで、
/// 認証手段（メール・パスワード／Google／将来のパスキー等）が何であっても
/// 登録が自動的に走るようにする。
///
/// `start()` はアプリ起動時に1回だけ呼び出す。
class FcmTokenSyncService {
  /// [tokenRefreshStream] はテストで差し替えるための引数。
  ///
  /// 省略すると `FirebaseMessaging.instance.onTokenRefresh` を購読する（本番はこちら）。
  /// Firebase の初期化が必要なため、単体テストでは代わりのストリームを渡す。
  FcmTokenSyncService(
    this._supabase,
    this._notificationService, {
    Stream<String>? tokenRefreshStream,
  }) : _tokenRefreshStream = tokenRefreshStream;

  final SupabaseClient _supabase;
  final NotificationPermissionService _notificationService;
  final Stream<String>? _tokenRefreshStream;

  StreamSubscription<AuthState>? _authStateSubscription;
  StreamSubscription<String>? _tokenRefreshSubscription;

  /// 登録処理を直列化するためのキュー
  ///
  /// サインインイベントとトークンリフレッシュが同時に発生しても、
  /// `user_fcm_tokens` への upsert が並行実行されないようにする。
  Future<void> _registrationQueue = Future<void>.value();

  bool _isStarted = false;

  /// 認証状態とFCMトークンの監視を開始する
  ///
  /// 多重購読を防ぐため、2回目以降の呼び出しは何もしない。
  void start() {
    if (_isStarted) {
      return;
    }
    _isStarted = true;

    // onAuthStateChange は ReplaySubject のため、購読が遅れても
    // アプリ起動時の initialSession（セッション復元）を取りこぼさない
    _authStateSubscription = _supabase.auth.onAuthStateChange.listen((data) {
      final isSignedInEvent =
          data.event == AuthChangeEvent.signedIn || data.event == AuthChangeEvent.initialSession;
      if (!isSignedInEvent || data.session == null) {
        return;
      }
      _scheduleRegistration(data.event.name);
    });

    // トークンのローテーション時にも登録し直す（アプリ起動時に1回だけ購読する）
    _tokenRefreshSubscription = (_tokenRefreshStream ?? FirebaseMessaging.instance.onTokenRefresh)
        .listen((_) {
          _scheduleRegistration('onTokenRefresh');
        });

    LoggerService.info('FCMトークン同期の監視を開始しました');
  }

  /// 監視を停止する
  Future<void> dispose() async {
    await _authStateSubscription?.cancel();
    await _tokenRefreshSubscription?.cancel();
    _authStateSubscription = null;
    _tokenRefreshSubscription = null;
    _isStarted = false;
  }

  /// 登録処理をキューに積む（直列実行）
  void _scheduleRegistration(String reason) {
    _registrationQueue = _registrationQueue.then((_) => _registerFcmToken(reason));
  }

  /// FCMトークンを登録する
  ///
  /// 例外はここで握りつぶす。キューを破壊すると以降の登録が
  /// 一切走らなくなり、プッシュ通知が届かなくなるため。
  Future<void> _registerFcmToken(String reason) async {
    try {
      if (_supabase.auth.currentSession == null) {
        return;
      }
      LoggerService.info('FCMトークン登録: 契機=$reason');
      await _notificationService.requestPermissionAfterLogin();
    } catch (error) {
      LoggerService.warn('FCMトークン登録に失敗しました: 契機=$reason', error);
    }
  }
}
