import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import '../core/services/device/device_id_service.dart';
import '../core/services/logger_service.dart';
import 'auth_service.dart';

/// 通知許可管理サービス
///
/// このサービスは以下の機能を提供します：
/// - ログイン成功時の通知許可処理とFCMトークン登録
class NotificationPermissionService {
  NotificationPermissionService(this._authService);

  final AuthService _authService;

  /// ログイン成功後に通知許可をリクエストし、FCMトークンを登録する
  ///
  /// ログインのたびに実行される（OS側でキャッシュするため許可ダイアログは再表示されない）
  Future<void> requestPermissionAfterLogin() async {
    try {
      await _requestPermission();
    } catch (e) {
      if (kDebugMode) {
        LoggerService.warn('通知許可リクエストエラー: $e');
      }
    }
  }

  /// Firebase Cloud Messaging (FCM) の通知許可をリクエストし、FCMトークンを取得・設定する
  ///
  /// このメソッドは以下の処理を順次実行します：
  /// 1. Firebase Messaging インスタンスから通知許可をリクエスト
  /// 2. FCMトークンを取得
  /// 3. 許可状況に応じてトークンと通知設定を保存
  ///
  /// **許可状況の処理：**
  /// - `authorized` または `provisional`：通知許可済みとして処理
  /// - その他：通知拒否として処理
  ///
  /// **エラーハンドリング：**
  /// - FCMトークン取得失敗時はデバッグコンソールに出力
  /// - メソッド全体の例外は無視（アプリクラッシュを防止）
  ///
  /// **依存関係：**
  /// - `FirebaseMessaging` インスタンス
  /// - `_authService.setFcmTokenAndNotifySetting()` メソッド
  Future<void> _requestPermission() async {
    try {
      final deviceIdService = DeviceIdService();
      final deviceId = await deviceIdService.getDeviceId();
      final deviceName = await deviceIdService.getDeviceName();

      // Request notification permission
      final NotificationSettings settings = await FirebaseMessaging.instance.requestPermission();

      final fcmToken = await FirebaseMessaging.instance.getToken();
      if (settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional) {
        if (fcmToken != null) {
          await _authService.setFcmTokenAndNotifySetting(
            fcmToken,
            true,
            deviceId: deviceId,
            deviceName: deviceName,
          );
        } else {
          if (kDebugMode) {
            LoggerService.warn('Failed to get FCM token');
          }
        }
      } else {
        if (fcmToken != null) {
          await _authService.setFcmTokenAndNotifySetting(
            fcmToken,
            false,
            deviceId: deviceId,
            deviceName: deviceName,
          );
        } else {
          if (kDebugMode) {
            LoggerService.warn('Failed to get FCM token');
          }
        }
        if (kDebugMode) {
          LoggerService.info('Notification permission denied by user');
        }
      }
    } catch (e) {
      if (kDebugMode) {
        LoggerService.warn('Error requesting notification permission: $e');
      }
    }
  }
}
