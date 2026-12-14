import 'dart:async';

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/services/logger_service.dart';

/// Crashlytics のユーザー識別子を認証状態の変化に紐づけて一元管理するサービス
///
/// 以前は `AuthService.signInWithEmailAndPassword` の成功後だけで設定していたため、
/// Google・パスキー・アプリ再起動後のセッション復元では識別子が設定されなかった。
///
/// このサービスは `onAuthStateChange` を唯一の起点にすることで、
/// ログイン手段が何であっても識別子（UUID。メールアドレスは使わない）が設定・消去される。
///
/// `start()` はアプリ起動時に1回だけ呼び出す。
class CrashlyticsUserSyncService {
  /// [crashlytics] はテストで差し替えるための引数。
  ///
  /// 省略すると `FirebaseCrashlytics.instance` を使う（本番はこちら）。
  /// Firebase が未初期化だと取得時に例外になるため、使う時点で遅延評価する。
  CrashlyticsUserSyncService(this._supabase, {FirebaseCrashlytics? crashlytics})
    : _crashlytics = crashlytics;

  final SupabaseClient _supabase;
  final FirebaseCrashlytics? _crashlytics;

  StreamSubscription<AuthState>? _authStateSubscription;

  /// 反映処理を直列化するためのキュー
  ///
  /// signedOut の直後に signedIn が来ても、イベントの順に反映され最後の状態が残る。
  Future<void> _queue = Future<void>.value();

  bool _isStarted = false;

  /// 最後に Crashlytics へ反映した状態
  ///
  /// [_hasSynced] が false の間は「起動直後で未反映」を表す。
  /// 反映済みのとき、null は「識別子を消した状態」、文字列は設定済みのユーザーID。
  bool _hasSynced = false;
  String? _lastUserId;

  /// 認証状態の監視を開始する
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
      // 許可リスト方式。tokenRefreshed などは約1時間ごとに届くため、何もせず読み飛ばす
      switch (data.event) {
        case AuthChangeEvent.signedIn:
        case AuthChangeEvent.initialSession:
          final userId = data.session?.user.id;
          _schedule(userId);
        case AuthChangeEvent.signedOut:
        case AuthChangeEvent.userDeleted:
          _schedule(null);
        case AuthChangeEvent.tokenRefreshed:
        case AuthChangeEvent.userUpdated:
        case AuthChangeEvent.mfaChallengeVerified:
        case AuthChangeEvent.passwordRecovery:
          break;
      }
    });

    LoggerService.info('Crashlyticsユーザー識別子の同期を開始しました');
  }

  /// 監視を停止する
  Future<void> dispose() async {
    await _authStateSubscription?.cancel();
    _authStateSubscription = null;
    _isStarted = false;
  }

  /// 反映処理をキューに積む（直列実行）。[userId] が null なら識別子を消す
  void _schedule(String? userId) {
    _queue = _queue.then((_) => _sync(userId));
  }

  /// Crashlytics へ反映する
  ///
  /// 例外はここで握りつぶす。キューを破壊すると以降の反映が止まるため。
  Future<void> _sync(String? userId) async {
    if (_hasSynced && _lastUserId == userId) {
      return;
    }
    try {
      final crashlytics = _crashlytics ?? FirebaseCrashlytics.instance;
      if (userId != null) {
        await crashlytics.setUserIdentifier(userId);
        await crashlytics.setCustomKey('auth_status', 'authenticated');
        await crashlytics.log('User signed in');
        if (kDebugMode) {
          LoggerService.info('Crashlytics: ユーザー識別子を設定 (UUID)');
        }
      } else {
        await crashlytics.setUserIdentifier('');
        await crashlytics.setCustomKey('auth_status', 'unauthenticated');
        await crashlytics.log('User signed out');
        if (kDebugMode) {
          LoggerService.info('Crashlytics: ユーザー識別子をクリア');
        }
      }
      _hasSynced = true;
      _lastUserId = userId;
    } catch (e) {
      // 途中で失敗すると Crashlytics 側の値と記録がずれる（前の利用者のUUIDが残りうる）。
      // 「未反映」に戻し、次のイベントでは同じ値でも必ずやり直す
      _hasSynced = false;
      // Crashlytics設定のエラーはアプリの動作に影響を与えないようキャッチ。
      // LoggerService.warn は release で Crashlytics へ送るため、release ではログしない
      if (kDebugMode) {
        LoggerService.warn('Crashlytics: ユーザー識別子の同期に失敗: $e');
      }
    }
  }
}
