import 'dart:async';

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/services/device/device_id_service.dart';
import '../core/services/logger_service.dart';
import '../data/repository/user_fcm_tokens.dart';

/// 認証関係の処理を行うクラス
class AuthService {
  AuthService(this._supabase, this._userFcmTokenRepository);

  final SupabaseClient _supabase;
  final UserFcmTokenRepository _userFcmTokenRepository;

  /// 旧 local_auth 方式で保存していたログイン情報のストレージ
  ///
  /// 書き込み時と同じ [IOSOptions] を指定しないと Keychain の項目を特定できないため、
  /// 旧実装（login.dart）と同じ設定を保つ。
  static const _legacyStorage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  /// 旧 local_auth 方式でパスワード原本を保存していたキー
  static const _legacyCredentialsKey = 'user_credentials';

  /// 旧 local_auth 方式で指紋認証の有効・無効を保存していたキー
  static const _legacyBiometricEnabledKey = 'biometric_enabled';

  /// 旧方式で端末に保存していたログイン情報を削除する（パスキー移行）
  ///
  /// パスワード原本を端末に残さないため、パスキー登録の有無に関わらず
  /// アプリ起動のたびに無条件で実行する。
  ///
  /// `supabase_session`（`SecureSessionStorage` のキー）は削除しない。
  /// 消すと全ユーザーが強制ログアウトになり、FCM の再登録が一斉に走るため。
  static Future<void> purgeLegacyCredentials() async {
    try {
      await _legacyStorage.delete(key: _legacyCredentialsKey);
      await _legacyStorage.delete(key: _legacyBiometricEnabledKey);
    } catch (error) {
      // 削除できなくてもアプリの起動は妨げない（次回起動時に再試行される）
      LoggerService.warn('旧ログイン情報の削除に失敗しました', error);
    }
  }

  /// 認証状態の確認
  bool isAuthenticated() {
    return _supabase.auth.currentUser != null;
  }

  /// ログインユーザ情報取得
  Future<String?> retrieveLoginUser() async {
    try {
      final User? user = _supabase.auth.currentUser;
      return user?.email;
    } catch (error) {
      rethrow;
    }
  }

  /// ユーザーIDを取得する共通関数
  String getUserId() {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      LoggerService.warn('ユーザーが認証されていません');
      // 通常のログインチェック失敗なのでCrashlyticsには記録しない
      throw Exception('ユーザーが認証されていません');
    }
    return userId;
  }

  /// ログイン状態をチェックする（例外をthrowしない）
  ///
  /// ディープリンク処理などでログイン状態を確認したいが、
  /// 例外をキャッチしたくない場合に使用する
  ///
  /// Returns: ログイン済みの場合はユーザーID、未ログインの場合はnull
  String? checkUserLoginStatus() {
    try {
      final userId = _supabase.auth.currentUser?.id;
      return userId;
    } catch (e) {
      // 予期しないエラーが発生した場合はログに記録してnullを返す
      LoggerService.warn('ログイン状態の確認中にエラーが発生しました: $e');
      return null;
    }
  }

  /// Emailとパスワードによるサインイン処理
  Future<void> signInWithEmailAndPassword(String email, String password) async {
    try {
      // Crashlyticsのユーザー識別子は CrashlyticsUserSyncService が認証状態の変化で設定する
      await _supabase.auth.signInWithPassword(email: email, password: password);
    } catch (error) {
      // メールアドレスやパスワード誤りの詳細はCrashlyticsに記録しない
      // エラーの種類のみ記録
      await FirebaseCrashlytics.instance.recordError(
        Exception('Email/password sign-in failed'),
        StackTrace.current,
        reason: 'Sign-in attempt failed (credentials not logged)',
      );
      rethrow;
    }
  }

  /// サインアウト処理
  ///
  /// サインアウト前に当該デバイスのFCMトークンを空にする（行は残す）。
  /// 呼び出し側に任せると書き忘れが起きて、ログアウト後も
  /// その端末にプッシュ通知が届き続けるため、ここで必ず実行する。
  /// 行を残すのは、この端末の通知設定（is_notify）を次のログインへ引き継ぐため。
  Future<void> signOutWithEmailAndPassword() async {
    try {
      await _clearFcmTokenForCurrentDevice();

      // Crashlyticsのユーザー識別子は CrashlyticsUserSyncService が signedOut で消す
      await _supabase.auth.signOut();
    } catch (error) {
      await FirebaseCrashlytics.instance.recordError(
        error,
        StackTrace.current,
        reason: 'Sign-out failed',
      );
      rethrow;
    }
  }

  /// Google OAuth でサインイン（Supabase Auth 経由）
  Future<void> signInWithGoogleOAuth() async {
    // Chrome Custom Tab 内では HTTPS App Links が確実に動作しないため、
    // カスタムスキームを debug/release 共通で使用する
    await _supabase.auth.signInWithOAuth(OAuthProvider.google, redirectTo: 'testingapp://callback');
  }

  /// デバイストークンの設定（デバイスID対応）
  ///
  /// [isNotify] はOSの通知許可状態だが、反映されるのは**この端末の初回登録時のみ**。
  /// 2回目以降（再ログイン時）はアプリ内の通知設定を維持する。
  Future<void> setFcmTokenAndNotifySetting(
    String fcmToken,
    bool isNotify, {
    required String deviceId,
    String? deviceName,
  }) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      LoggerService.warn('FCMトークン登録: ユーザーが未ログインのためスキップ');
      return;
    }
    try {
      if (kDebugMode) {
        LoggerService.info('デバイストークン登録');
      }
      await _userFcmTokenRepository.upsertFcmToken(
        userId: userId,
        deviceId: deviceId,
        deviceName: deviceName,
        fcmToken: fcmToken,
        isNotify: isNotify,
      );
    } catch (error) {
      // FCMトークン設定のエラーをCrashlyticsに記録（UUIDは含まれる）
      await FirebaseCrashlytics.instance.recordError(
        error,
        StackTrace.current,
        reason: 'FCM token registration failed',
      );
      rethrow;
    }
  }

  /// ログアウト時に当該デバイスのFCMトークンを空にする（行は残す）
  Future<void> clearFcmToken(String deviceId) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      return;
    }
    try {
      await _userFcmTokenRepository.clearFcmToken(userId, deviceId);
    } catch (error) {
      if (kDebugMode) {
        LoggerService.warn('FCMトークンのクリアに失敗: $error');
      }
    }
  }

  /// このデバイスのFCMトークンを空にする
  ///
  /// デバイスID取得やDB更新で失敗してもサインアウト自体は続行させる
  /// （ログアウトできないほうが利用者にとって重大なため）。
  Future<void> _clearFcmTokenForCurrentDevice() async {
    try {
      final deviceId = await DeviceIdService().getDeviceId();
      await clearFcmToken(deviceId);
    } catch (error) {
      LoggerService.warn('サインアウト時のFCMトークンのクリアに失敗しました', error);
    }
  }
}
