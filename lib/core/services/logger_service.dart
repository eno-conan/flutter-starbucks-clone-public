import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';

/// アプリ全体で使用するロガーサービス
///
/// `logger` パッケージの既定フィルタ（`DevelopmentFilter`）はデバッグビルドでしか
/// 出力しないため、リリースビルドではコンソールログが一切残らない。
/// そのため警告以上は Crashlytics へも送り、リリース環境でも原因を追えるようにする。
///
/// コンソールへの出力をリリースでも有効にはしない。端末のログに
/// アプリ内部の情報が残るのを避けるため、送り先は Crashlytics に限定する。
class LoggerService {
  static final Logger _logger = Logger(printer: PrettyPrinter(printTime: true));

  /// 情報レベルのログ出力
  static void info(String message, [dynamic error]) {
    _logger.i(message, error: error);
  }

  /// 警告レベルのログ出力
  static void warn(String message, [dynamic error, StackTrace? stackTrace]) {
    _logger.w(message, error: error, stackTrace: stackTrace);
    _recordToCrashlytics(message, error, stackTrace);
  }

  /// エラーレベルのログ出力
  static void error(String message, [dynamic error, StackTrace? stackTrace]) {
    _logger.e(message, error: error, stackTrace: stackTrace);
    _recordToCrashlytics(message, error, stackTrace);
  }

  /// デバッグレベルのログ出力
  static void debug(String message, [dynamic error]) {
    _logger.d(message, error: error);
  }

  /// トレースレベルのログ出力
  static void trace(String message, [dynamic error]) {
    _logger.t(message, error: error);
  }

  /// 致命的エラーレベルのログ出力
  static void fatal(String message, [dynamic error, StackTrace? stackTrace]) {
    _logger.f(message, error: error, stackTrace: stackTrace);
    _recordToCrashlytics(message, error, stackTrace);
  }

  /// リリースビルド時に Crashlytics へ記録する
  ///
  /// 例外オブジェクトがある場合のみ非致命エラーとして送る。
  /// メッセージだけの警告まで送ると件数が膨らむため、そちらはパンくずに留める。
  ///
  /// Crashlytics 未初期化などで失敗してもアプリの動作を妨げない。
  /// ログ出力が原因でアプリが落ちるほうが重大なため、例外は握りつぶす。
  static void _recordToCrashlytics(String message, dynamic error, StackTrace? stackTrace) {
    if (!kReleaseMode) {
      return;
    }
    try {
      FirebaseCrashlytics.instance.log(message);
      if (error != null) {
        FirebaseCrashlytics.instance.recordError(error, stackTrace, reason: message);
      }
    } catch (_) {
      // 記録できなくても処理は継続する
    }
  }
}
