import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:testingapp/config/app_router.dart';
import 'package:testingapp/config/routes/poc_routes.dart';

/// 期待する挙動（Issue #1130）: 開発用（POC）のルートは、リリースビルドでは登録しない。
/// 会員登録（`/starbucks_signup_page`）のように、ディープリンクが使うルートは残す。

/// シェルの中も含めて、登録されているパスをすべて集める。
Set<String> _collectPaths(List<RouteBase> routes) {
  final paths = <String>{};
  void visit(RouteBase route) {
    if (route is GoRoute) {
      paths.add(route.path);
    }
    route.routes.forEach(visit);
    if (route is StatefulShellRoute) {
      for (final branch in route.branches) {
        branch.routes.forEach(visit);
      }
    }
  }

  routes.forEach(visit);
  return paths;
}

/// シェルの中も含めて、登録されているルートの遷移先のパスをすべて集める（`:id` は仮の値に置き換える）。
List<String> _collectFullPaths(List<RouteBase> routes) {
  final paths = <String>[];
  void visit(RouteBase route, String parent) {
    var current = parent;
    if (route is GoRoute) {
      // 子のルートは、`/` から始まる書き方でも、親のパスの後ろに付く（例: 親 + `/mobile_order_products`）
      final joined = parent.isEmpty
          ? route.path
          : '$parent/${route.path.replaceFirst(RegExp(r'^/'), '')}';
      current = joined.replaceAll(RegExp(r':\w+'), 'x');
      paths.add(current);
    }
    for (final child in route.routes) {
      visit(child, current);
    }
    if (route is StatefulShellRoute) {
      for (final branch in route.branches) {
        for (final child in branch.routes) {
          visit(child, current);
        }
      }
    }
  }

  for (final route in routes) {
    visit(route, '');
  }
  return paths;
}

void main() {
  group('AppRouter のルート定義（#1132）', () {
    // 期待する挙動: 登録したどのパスでも、ルートに行き着く。未登録のパスは、行き着かない
    // （行き着かないパスは、アプリの errorBuilder が ErrorScreen を出す: 設計書 0009 の 3.11）。
    for (final includePoc in <bool>[false, true]) {
      test('includePoc: $includePoc のとき、登録した全パスが、ルートに行き着くこと', () {
        final router = GoRouter(routes: AppRouter.routesFor(includePoc: includePoc));
        addTearDown(router.dispose);
        final paths = _collectFullPaths(AppRouter.routesFor(includePoc: includePoc));

        expect(paths, isNotEmpty);
        expect(paths, contains('/starbucks_signup_page'), reason: '前提: パスを集められている');
        final unresolved = <String>[
          for (final path in paths)
            if (router.configuration.findMatch(Uri(path: path)).isError) path,
        ];
        expect(unresolved, isEmpty, reason: '登録したのに、ルートに行き着かないパス');
      });
    }

    test('登録していないパスは、ルートに行き着かないこと', () {
      final router = GoRouter(routes: AppRouter.routesFor(includePoc: false));
      addTearDown(router.dispose);

      expect(router.configuration.findMatch(Uri(path: '/no_such_route')).isError, isTrue);
    });

    test('POC のルートは、includePoc が false のとき、パスとして行き着かないこと', () {
      final router = GoRouter(routes: AppRouter.routesFor(includePoc: false));
      addTearDown(router.dispose);

      expect(router.configuration.findMatch(Uri(path: '/poc-home')).isError, isTrue);
    });
  });

  group('AppRouter.routesFor', () {
    test('includePoc が false のとき、POC のルートを含まないこと', () {
      final pocPaths = _collectPaths(PocRoutes.routes);
      final paths = _collectPaths(AppRouter.routesFor(includePoc: false));

      expect(pocPaths, contains('/poc-home'), reason: '前提: POC のパスを集められている');
      expect(paths.intersection(pocPaths), isEmpty);
    });

    test('includePoc が true のとき、POC のルートを含むこと', () {
      final pocPaths = _collectPaths(PocRoutes.routes);
      final paths = _collectPaths(AppRouter.routesFor(includePoc: true));

      expect(paths.containsAll(pocPaths), isTrue);
    });

    test('includePoc が false でも、会員登録（ディープリンクの遷移先）のルートは残ること', () {
      final paths = _collectPaths(AppRouter.routesFor(includePoc: false));

      expect(paths, contains('/starbucks_signup_page'));
      expect(paths, contains('/starbucks_top_page'));
    });
  });
}
