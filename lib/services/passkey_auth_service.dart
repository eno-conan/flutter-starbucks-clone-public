import 'package:flutter/foundation.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/exceptions.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/services/logger_service.dart';

/// パスキー処理の失敗種別
///
/// UI 層が `passkeys` パッケージの例外型を直接知らずに分岐できるようにするための区分。
/// パスキーを撤去する場合はこのファイルごと削除すれば済むようにしている。
enum PasskeyFailureType {
  /// ユーザーが OS のダイアログをキャンセルした（UI では何も表示しない）
  cancelled,

  /// この端末に利用できるパスキーが登録されていない
  noCredentials,

  /// 端末・OS がパスキーに対応していない
  unsupported,

  /// 同じアカウントのパスキーが既にこの端末に存在する
  alreadyRegistered,

  /// Google アカウント未ログインなど、OS 側の前提条件が満たされていない
  osAccountRequired,

  /// assetlinks.json / apple-app-site-association などのプラットフォーム設定不備
  notConfigured,

  /// Supabase 側の検証失敗
  server,

  /// 上記以外
  unknown,
}

/// パスキー処理の失敗を表す例外
///
/// [userMessage] はそのまま画面に表示できる日本語メッセージ。
class PasskeyException implements Exception {
  const PasskeyException(this.type, this.userMessage);

  final PasskeyFailureType type;
  final String userMessage;

  /// ユーザー操作によるキャンセルかどうか（SnackBar を出さない判定に使う）
  bool get isCancelled => type == PasskeyFailureType.cancelled;

  @override
  String toString() => 'PasskeyException(${type.name}): $userMessage';
}

/// パスキー（WebAuthn）認証を扱うサービス
///
/// `supabase_flutter` のパスキー API は experimental のため、
/// 直接呼び出す箇所をこのクラスに閉じ込める。
///
/// パスキーは既存ユーザーへの「追加の認証手段」であり、新規ユーザーは作らない。
/// そのため `auth.users.id` は変化せず、`user_fcm_tokens` の行はそのまま有効。
class PasskeyAuthService {
  PasskeyAuthService(this._supabase, this._authenticator);

  final SupabaseClient _supabase;
  final PasskeyAuthenticator _authenticator;

  /// この端末でパスキーが利用可能か
  ///
  /// 画面ロック未設定・OS 非対応などの場合に false を返す。
  /// 判定自体が失敗した場合も「使えない」として扱い、従来のログイン導線を残す。
  ///
  /// `canAuthenticate()` は deprecated のため `getAvailability()` を使う。
  /// `getAvailability()` の戻り値はプラットフォームごとにメソッドと型が分かれており
  /// （`android()` → `AvailabilityTypeAndroid` / `iOS()` → `AvailabilityTypeIOS`）、
  /// 内部実装が結果を各型へキャストするため、実行中のプラットフォームに対応する
  /// メソッド以外を呼ぶと失敗する。そのため必ず分岐して呼び出す。
  Future<bool> isAvailable() async {
    try {
      final availability = _authenticator.getAvailability();

      if (defaultTargetPlatform == TargetPlatform.android) {
        final result = await availability.android();
        return result.hasPasskeySupport;
      }

      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final result = await availability.iOS();
        return result.hasPasskeySupport;
      }

      // 対象プラットフォームは iOS / Android のみ。それ以外は利用不可として扱う。
      return false;
    } catch (error) {
      LoggerService.warn('パスキーの利用可否判定に失敗しました', error);
      return false;
    }
  }

  /// サインイン済みユーザーにパスキーを登録する
  ///
  /// [friendlyName] は OS のパスキー一覧に表示されるラベル。
  Future<void> register({String? friendlyName}) async {
    if (_supabase.auth.currentUser == null) {
      LoggerService.warn('パスキー登録: 未ログインのため中止しました');
      throw const PasskeyException(PasskeyFailureType.server, 'ログインしてからパスキーを登録してください');
    }

    try {
      await _supabase.auth.registerPasskey(_authenticator, friendlyName: friendlyName);
      LoggerService.info('パスキーを登録しました');
    } catch (error) {
      throw _mapError(error, '登録');
    }
  }

  /// パスキーでサインインする
  ///
  /// 成功すると `AuthChangeEvent.signedIn` が発火し、
  /// `FcmTokenSyncService` が FCM トークンを登録する。
  Future<void> signIn() async {
    try {
      await _supabase.auth.signInWithPasskey(_authenticator);
      LoggerService.info('パスキーでログインしました');
    } catch (error) {
      throw _mapError(error, 'ログイン');
    }
  }

  /// 登録済みパスキーの一覧を取得する
  Future<List<Passkey>> list() async {
    try {
      return await _supabase.auth.passkey.list();
    } catch (error) {
      throw _mapError(error, '一覧取得');
    }
  }

  /// パスキーを削除する
  Future<void> delete(String passkeyId) async {
    try {
      await _supabase.auth.passkey.delete(passkeyId: passkeyId);
      LoggerService.info('パスキーを削除しました');
    } catch (error) {
      throw _mapError(error, '削除');
    }
  }

  /// 例外を UI で扱える [PasskeyException] へ変換する
  ///
  /// チャレンジ・credential・passkeyId は機密情報のためログに出さない。
  /// ここでログに残すのは失敗した操作名と例外の種別のみ。
  PasskeyException _mapError(Object error, String operation) {
    if (error is PasskeyException) {
      return error;
    }

    if (error is PasskeyAuthCancelledException) {
      LoggerService.info('パスキー$operationをキャンセルしました');
      return const PasskeyException(PasskeyFailureType.cancelled, '');
    }

    if (error is NoCredentialsAvailableException) {
      LoggerService.warn('パスキー$operation: 利用できるパスキーがありません');
      return const PasskeyException(
        PasskeyFailureType.noCredentials,
        'この端末にパスキーがありません。メールアドレスでログインしてください',
      );
    }

    if (error is DeviceNotSupportedException || error is PasskeyUnsupportedException) {
      LoggerService.warn('パスキー$operation: 端末が対応していません');
      return const PasskeyException(PasskeyFailureType.unsupported, 'この端末はパスキーに対応していません');
    }

    if (error is ExcludeCredentialsCanNotBeRegisteredException) {
      LoggerService.warn('パスキー$operation: この端末には既に登録済みです');
      return const PasskeyException(PasskeyFailureType.alreadyRegistered, 'この端末には既にパスキーが登録されています');
    }

    if (error is MissingGoogleSignInException || error is SyncAccountNotAvailableException) {
      LoggerService.warn('パスキー$operation: OS 側のアカウント設定が不足しています');
      return const PasskeyException(
        PasskeyFailureType.osAccountRequired,
        '端末に Google アカウントと画面ロックを設定してからお試しください',
      );
    }

    if (error is DomainNotAssociatedException) {
      // assetlinks.json / apple-app-site-association の配信不備。
      // 利用者側では解決できないため、フォールバック導線を案内する。
      LoggerService.warn('パスキー$operation: ドメイン紐づけ設定が未反映です', error);
      return const PasskeyException(
        PasskeyFailureType.notConfigured,
        'パスキーを利用できません。メールアドレスでログインしてください',
      );
    }

    if (error is AuthException) {
      LoggerService.warn('パスキー$operationにサーバ側で失敗しました', error);
      return PasskeyException(PasskeyFailureType.server, 'パスキーでの$operationに失敗しました');
    }

    LoggerService.warn('パスキー$operationに失敗しました', error);
    return PasskeyException(PasskeyFailureType.unknown, 'パスキーでの$operationに失敗しました');
  }
}
