import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/constants/text_scale.dart';

// 画面のはみ出し（RenderFlex overflowed）を、画面幅 × 文字サイズの総当たりで見つけるヘルパー（#1397）。
//
// はみ出しは Widget テストでは例外になるので、描画するだけでテストが失敗する。

/// 確かめる画面幅。384 は、`responsiveDimensionsProvider` がレイアウトを切り替える境目。
const List<double> layoutWidths = <double>[360, 384];

/// 確かめる文字の倍率（標準と、アプリが許す最大）。
const List<double> layoutTextScales = <double>[1, maxTextScaleFactor];

const double _layoutHeight = 640;

/// アプリのフォントを読み込む。
///
/// テスト用の既定フォントは実際より幅が広く、実機では起きないはみ出しが出るため。
Future<void> _loadAppFonts() async {
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
  for (final family in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(family['family'] as String);
    for (final font in (family['fonts'] as List<dynamic>).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

/// [body] を、[layoutWidths] × [layoutTextScales] の組み合わせごとに実行する。
///
/// [body] は、渡された `size` で画面を描画する。ダイアログなどは、[body] の中で開く。
void testLayoutMatrix(
  String description,
  Future<void> Function(WidgetTester tester, Size size) body,
) {
  group(description, () {
    setUpAll(_loadAppFonts);

    for (final width in layoutWidths) {
      for (final scale in layoutTextScales) {
        testWidgets('幅 ${width.toInt()} / 文字 $scale 倍で、はみ出さないこと', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          await body(tester, Size(width, _layoutHeight));
        });
      }
    }
  });
}
