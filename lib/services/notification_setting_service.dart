import '../core/models/user_fcm_token.dart';
import '../data/repository/user_fcm_tokens.dart';

/// この端末の通知設定の読み書きを、画面から使える形にする。
///
/// [UserFcmTokenRepository] の薄い包み。画面が `data/` を直接 import しないために置く。
class NotificationSettingService {
  NotificationSettingService(this._repository);

  final UserFcmTokenRepository _repository;

  /// この端末の通知設定を取得する。行が無ければ null。
  Future<UserFcmToken?> getNotificationStatus({required String userId, required String deviceId}) =>
      _repository.getNotificationStatus(userId: userId, deviceId: deviceId);

  /// この端末の通知設定を更新する。更新できたら true、この端末の行が無ければ false。
  Future<bool> updateNotificationStatus({
    required String userId,
    required String deviceId,
    required bool status,
  }) => _repository.updateNotificationStatus(userId: userId, deviceId: deviceId, status: status);
}
