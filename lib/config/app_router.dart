import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';

import 'routes/auth_routes.dart';
import 'routes/main_routes.dart';
import 'routes/poc_routes.dart';

///ルート一覧を定義
final class AppRouter {
  static List<RouteBase> get routes => routesFor(includePoc: kDebugMode);

  /// ルート一覧を組み立てる。
  ///
  /// 開発用（POC）のルートは [includePoc] が `true` のときだけ含める（アプリは `kDebugMode`）。
  /// 理由: リリースビルドに、`/search` や `/profile` のような開発用の画面を残さないため（#1130）。
  static List<RouteBase> routesFor({required bool includePoc}) => [
    ...AuthRoutes.routes,
    ...MainRoutes.routes,
    if (includePoc) ...PocRoutes.routes,
  ];

  // 他、必要になるかもしれないルート
  static List<RouteBase> routeListOld = [];
}
