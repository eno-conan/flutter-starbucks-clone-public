import 'dart:io';

// はみ出しの総当たりテスト（layout_matrix.dart）の書き忘れを見つける部品（#1397）。
//
// パスは、すべてリポジトリのルートからの相対パス（区切りは `/`）。

/// ルート定義のうち、本番の画面を持つファイル（POC は対象外）。
const List<String> _routeFiles = <String>[
  'lib/config/routes/auth_routes.dart',
  'lib/config/routes/main_routes.dart',
];

/// ルート定義が import しているが、画面ではないもの。
const Set<String> _notScreens = <String>{
  'lib/app/app_shell.dart',
  'lib/core/models/store_order.dart',
  'lib/shared/widgets/store_account_guard.dart',
};

final RegExp _importPattern = RegExp(r'''^import\s+['"]([^'"]+)['"]''', multiLine: true);

/// [path] の Dart ファイルが import している、このアプリのファイル。
Set<String> importsOf(String path) {
  final base = Uri.parse('file:///$path');
  final result = <String>{};
  for (final match in _importPattern.allMatches(File(path).readAsStringSync())) {
    final target = match.group(1)!;
    if (target.startsWith('package:testingapp/')) {
      result.add(target.replaceFirst('package:testingapp/', 'lib/'));
    } else if (!target.contains(':')) {
      result.add(base.resolve(target).path.substring(1));
    }
  }
  return result;
}

/// ルート定義にある画面のファイル。
Set<String> routedScreens() => <String>{
  for (final routeFile in _routeFiles)
    ...importsOf(routeFile).where(
      (path) =>
          path.startsWith('lib/screens/') ||
          path.startsWith('lib/shared/widgets/') ||
          path.startsWith('lib/app/'),
    ),
}.difference(_notScreens);

/// 総当たりテスト（`testLayoutMatrix` を使うテスト）が import しているファイル。
Set<String> layoutTestedFiles() => <String>{
  for (final file in Directory('test').listSync(recursive: true).whereType<File>())
    if (file.path.endsWith('_test.dart') && file.readAsStringSync().contains('testLayoutMatrix('))
      ...importsOf(file.path.replaceAll(r'\', '/')),
};

/// [screen] を構成するファイル（画面自身と、そこから import する `lib/screens/` の部品）。
///
/// 他の画面（[screens]）は、遷移先として import しているだけなので含めない。
Set<String> filesOfScreen(
  String screen,
  Set<String> screens, {
  Set<String> Function(String path) imports = importsOf,
}) {
  final result = <String>{screen};
  final queue = <String>[screen];
  while (queue.isNotEmpty) {
    for (final next in imports(queue.removeLast())) {
      if (next.startsWith('lib/screens/') && !screens.contains(next) && result.add(next)) {
        queue.add(next);
      }
    }
  }
  return result;
}
