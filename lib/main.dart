import 'dart:async';
import 'dart:ui';

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'config/app_initializer.dart';
import 'config/observers.dart';

void main() async {
  runZonedGuarded(
    () async {
      // Flutterエンジンの初期化
      WidgetsFlutterBinding.ensureInitialized();

      // アプリの初期化処理（Firebase初期化 + Crashlytics設定を含む）
      await AppInitializer.initializeApp();

      // UIツリー外の非同期エラー（Isolateエラー等）を Crashlytics に送る
      PlatformDispatcher.instance.onError = (error, stack) {
        FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
        return true;
      };

      // アプリ起動時のエラーハンドリング
      try {
        runApp(ProviderScope(observers: [Observers()], child: const TestingApp()));
      } catch (e, stack) {
        FirebaseCrashlytics.instance.recordError(e, stack, reason: 'Error during app startup');
        rethrow;
      }
    },
    (error, stack) {
      // キャッチされなかった非同期エラーをCrashlyticsに記録
      FirebaseCrashlytics.instance.recordError(
        error,
        stack,
        reason: 'Uncaught async error in main zone',
      );
    },
  );
}
