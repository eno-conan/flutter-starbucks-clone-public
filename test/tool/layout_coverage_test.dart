import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../helpers/layout_coverage.dart';

// 画面の、はみ出しの総当たりテストの書き忘れを防ぐ（#1397）。
//
// 失敗したら、`testLayoutMatrix` を使うテストを足す。
// 例: test/screens/starbucks_user_side/gift/layout_test.dart

/// 総当たりテストがまだ無い画面。テストを足したら消す。**新しい画面は足さない。**
///
/// ここにある画面（とその部品）を直す PR は、CI で失敗する。直すときにテストを足す。
const Set<String> _notYetTested = <String>{};

/// Widget テストでは描画できない画面と、その理由。
const Map<String, String> _cannotTest = <String, String>{
  'lib/screens/starbucks_user_side/map/main.dart': 'GoogleMap のネイティブ描画（吹き出しは別にテストする）',
  'lib/screens/starbucks_user_side/mobile_order_pay/store/store_selection.dart':
      'GoogleMap の地図タブを含む（「近くの店舗」タブは tab_close_distance_store の総当たりテストで見る）',
};

void main() {
  final screens = routedScreens();
  final tested = layoutTestedFiles();

  test('ルートにある画面は、総当たりテストか除外の一覧のどちらかに入っていること', () {
    final missing = screens
        .difference(tested)
        .difference(_notYetTested)
        .difference(_cannotTest.keys.toSet());

    expect(missing, isEmpty, reason: '総当たりテスト（testLayoutMatrix）を足してください');
  });

  test('除外の一覧に、テスト済みの画面やルートに無い画面が残っていないこと', () {
    final excluded = <String>{..._notYetTested, ..._cannotTest.keys};

    expect(excluded.intersection(tested), isEmpty, reason: 'テスト済みなので一覧から消してください');
    expect(excluded.difference(screens), isEmpty, reason: 'ルートに無いので一覧から消してください');
  });

  test('直した画面に、総当たりテストがあること', () {
    // CI が PR の変更ファイル（空白区切り）を渡す。手元では空なので素通りする
    final changed = (Platform.environment['LAYOUT_CHANGED_FILES'] ?? '')
        .split(RegExp(r'\s+'))
        .where((path) => path.isNotEmpty)
        .toSet();

    final violations = <String>[
      for (final screen in _notYetTested)
        for (final file in filesOfScreen(screen, screens).intersection(changed).difference(tested))
          '$file（画面: $screen）',
    ];

    expect(violations, isEmpty, reason: '直した画面の総当たりテストを足し、_notYetTested から消してください');
  });

  test('画面の部品は含め、遷移先の他の画面は含めないこと', () {
    const graph = <String, Set<String>>{
      'lib/screens/a/main.dart': {'lib/screens/a/part.dart', 'lib/screens/b/main.dart'},
      'lib/screens/a/part.dart': {'lib/screens/a/deep.dart', 'lib/shared/widgets/c.dart'},
    };

    final files = filesOfScreen('lib/screens/a/main.dart', {
      'lib/screens/a/main.dart',
      'lib/screens/b/main.dart',
    }, imports: (path) => graph[path] ?? <String>{});

    expect(files, {
      'lib/screens/a/main.dart',
      'lib/screens/a/part.dart',
      'lib/screens/a/deep.dart',
    });
  });
}
