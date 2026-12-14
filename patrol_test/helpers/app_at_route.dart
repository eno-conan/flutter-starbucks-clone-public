import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:testingapp/config/app_router.dart';
import 'package:testingapp/shared/widgets/app_text_scale_limit.dart';

/// [location] の画面だけを開く最小アプリ。
/// `AppRouter.routes` を再利用するため、ルーティングとシェル（StatefulShellRoute）が実物のまま動く。
/// 削除した `integration_test/store_map_tab_cases.dart` と同じ作り（#1306 で patrol に移した）。
///
/// [textScale] を渡すと、端末の文字サイズ設定がその倍率のときの表示になる。
/// 実アプリ（`app.dart`）と同じく [AppTextScaleLimit] で上限（`maxTextScaleFactor`）に抑える。
Widget buildAppAt(String location, {double? textScale}) => ProviderScope(
  child: MaterialApp.router(
    routerConfig: GoRouter(initialLocation: location, routes: AppRouter.routes),
    builder: textScale == null
        ? null
        : (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: AppTextScaleLimit(child: child ?? const SizedBox.shrink()),
          ),
  ),
);
