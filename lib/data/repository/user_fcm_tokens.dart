import 'package:supabase_flutter/supabase_flutter.dart';
import '../../constants/supabase_tables.dart';
import '../../core/models/user_fcm_token.dart';
import '../../core/services/logger_service.dart';

class UserFcmTokenRepository {
  UserFcmTokenRepository(this._supabase);
  final SupabaseClient _supabase;

  /// この端末の通知設定を取得する
  ///
  /// 通知設定（is_notify）は端末ごとに持つ。同じユーザーが複数の端末でログインすると
  /// `user_id` だけでは複数行に当たるため、必ず [deviceId] でも絞り込む。
  /// 主キー `(user_id, device_id)` により、当たる行は高々 1 行になる。
  ///
  /// この端末の行がまだ無い（FCMトークンの登録前）場合は null を返す。
  Future<UserFcmToken?> getNotificationStatus({
    required String userId,
    required String deviceId,
  }) async {
    final response = await _supabase
        .from(Tables.userFcmTokens)
        .select('is_notify')
        .eq('user_id', userId)
        .eq('device_id', deviceId)
        .maybeSingle();
    if (response == null) {
      return null;
    }
    return UserFcmToken.fromJson(response);
  }

  /// この端末の通知設定（is_notify）を更新する
  ///
  /// 他の端末の行は変更しない。更新できた（この端末の行があった）場合は true、
  /// 行が無くて何も更新されなかった場合は false を返す。
  Future<bool> updateNotificationStatus({
    required String userId,
    required String deviceId,
    required bool status,
  }) async {
    final List<Map<String, dynamic>> updatedRows = await _supabase
        .from(Tables.userFcmTokens)
        .update({'is_notify': status})
        .eq('user_id', userId)
        .eq('device_id', deviceId)
        .select('device_id');
    return updatedRows.isNotEmpty;
  }

  /// FCMトークンを登録する（デバイスID単位）
  ///
  /// [isNotify] は**この端末の初回登録時の初期値**としてのみ使う。
  /// 既に行がある場合、通知設定は保存済みの値をそのまま維持する。
  ///
  /// 以前は upsert で毎回 `is_notify` を書いていたため、再ログインのたびに
  /// OS の通知許可状態で上書きされ、利用者が通知設定画面でオフにした設定が
  /// true に戻っていた。アプリ内の設定は利用者の明示的な意思表示なので、
  /// ログインという別の操作で書き換えない。
  ///
  /// OS 側で通知を拒否している場合も `is_notify` は変更しない。
  /// 配信は OS が止めるため実害はなく、再許可したときにアプリ内で
  /// 設定し直す手間を増やさないほうがよい。
  Future<void> upsertFcmToken({
    required String userId,
    required String deviceId,
    String? deviceName,
    required String fcmToken,
    required bool isNotify,
  }) async {
    // 既存行はトークン関連のカラムだけ更新する（is_notify は含めない）
    final List<Map<String, dynamic>> updatedRows = await _supabase
        .from(Tables.userFcmTokens)
        .update({'fcm_token': fcmToken, 'device_name': deviceName})
        .eq('user_id', userId)
        .eq('device_id', deviceId)
        .select('device_id');

    if (updatedRows.isEmpty) {
      // この端末では初回登録なので、OS の許可状態を初期値として書き込む
      await _supabase.from(Tables.userFcmTokens).insert({
        'user_id': userId,
        'device_id': deviceId,
        'device_name': deviceName,
        'fcm_token': fcmToken,
        'is_notify': isNotify,
      });
    }

    await _removeStaleRowsForSameToken(userId: userId, deviceId: deviceId, fcmToken: fcmToken);
  }

  /// 同じFCMトークンを持つ、device_id だけが異なる行を削除する
  ///
  /// FCMトークンは端末のアプリインストール単位で一意なため、
  /// 「同一ユーザー・同一トークン・別 device_id」の行は、
  /// 同じインストールが過去に別の device_id で登録した残骸に限られる。
  ///
  /// 具体的には、Android の device_id を Build.ID から UUID へ変更した際に
  /// 発生する古い行が該当する。放置すると `pushNotify` が user_id で
  /// 取得した複数行に同じトークンが含まれ、同じ端末へ通知が重複して届く。
  ///
  /// upsert 自体は成功しているため、掃除の失敗で登録を失敗扱いにはしない。
  Future<void> _removeStaleRowsForSameToken({
    required String userId,
    required String deviceId,
    required String fcmToken,
  }) async {
    try {
      await _supabase
          .from(Tables.userFcmTokens)
          .delete()
          .eq('user_id', userId)
          .eq('fcm_token', fcmToken)
          .neq('device_id', deviceId);
    } catch (error) {
      LoggerService.warn('古いdevice_idのFCMトークン行の削除に失敗しました', error);
    }
  }

  /// この端末の FCM トークンを空にする（行は残す）
  ///
  /// ログアウト後にこの端末へ通知が届かないようにするための処理。
  /// `pushNotify` は `fcm_token` が空の行へ送信しないため、行を消さなくても目的は果たせる。
  ///
  /// 行を消すと `is_notify`（この端末の通知設定）も消え、次のログインで
  /// OS の許可状態から作り直されてしまう（OFF にしていても ON に戻る）。
  /// 行を残せば、再ログイン時は [upsertFcmToken] の更新経路に乗り、`is_notify` が維持される。
  Future<void> clearFcmToken(String userId, String deviceId) async {
    await _supabase
        .from(Tables.userFcmTokens)
        .update({'fcm_token': null})
        .eq('user_id', userId)
        .eq('device_id', deviceId);
  }
}
