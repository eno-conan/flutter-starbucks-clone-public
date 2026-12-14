import 'dart:io';
import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../logger_service.dart';

/// デバイス固有IDと端末名を取得するサービス
///
/// `user_fcm_tokens` の複合主キー `(user_id, device_id)` に使われるため、
/// device_id は **端末ごとに一意** でなければならない。
///
/// 以前は Android で `AndroidDeviceInfo.id`（= `android.os.Build.ID`）を返していたが、
/// これは OS ビルドの識別子であり、同じビルドで動く全端末で同じ値になる。
/// そのため次の2つの不具合が起きていた:
///
/// - device_id のグローバルユニーク制約により、2人目以降のユーザーの
///   FCMトークン登録が一意制約違反で失敗する
/// - 同一ユーザーが同じビルドの端末を複数台使っても1行に潰れ、
///   マルチデバイス対応が機能しない
///
/// Android には信頼できる端末固有IDが存在しないため、初回に UUID を生成して
/// セキュアストレージへ永続化する方式に変更した。
class DeviceIdService {
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );
  static const _deviceIdKey = 'device_id';

  /// 同時に複数回呼ばれてもIDが二重生成されないよう、生成処理を共有する
  static Future<String>? _persistedDeviceIdFuture;

  /// 端末ごとに一意なIDを取得する
  Future<String> getDeviceId() async {
    if (Platform.isIOS) {
      // identifierForVendor はベンダー単位・端末単位で一意なためそのまま使える
      final info = await DeviceInfoPlugin().iosInfo;
      final identifierForVendor = info.identifierForVendor;
      if (identifierForVendor != null && identifierForVendor.isNotEmpty) {
        return identifierForVendor;
      }
    }
    return _persistedDeviceId();
  }

  Future<String?> getDeviceName() async {
    final deviceInfo = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      final info = await deviceInfo.androidInfo;
      return '${info.manufacturer} ${info.model}';
    } else if (Platform.isIOS) {
      final info = await deviceInfo.iosInfo;
      return info.name;
    }
    return null;
  }

  /// セキュアストレージに保存したIDを返す（なければ生成して保存する）
  Future<String> _persistedDeviceId() {
    return _persistedDeviceIdFuture ??= _loadOrCreateDeviceId();
  }

  static Future<String> _loadOrCreateDeviceId() async {
    try {
      final stored = await _storage.read(key: _deviceIdKey);
      if (stored != null && stored.isNotEmpty) {
        return stored;
      }
    } catch (error) {
      LoggerService.warn('デバイスIDの読み込みに失敗しました。再生成します', error);
    }

    final generated = _generateUuidV4();
    try {
      await _storage.write(key: _deviceIdKey, value: generated);
    } catch (error) {
      // 保存に失敗してもアプリ実行中は同じIDを使い続けるため、致命的ではない
      LoggerService.warn('デバイスIDの保存に失敗しました', error);
    }
    return generated;
  }

  /// UUID v4 を生成する
  ///
  /// この用途のためだけに uuid パッケージへ依存したくないため自前で生成する。
  static String _generateUuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant 10x
    final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}'
        '-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
