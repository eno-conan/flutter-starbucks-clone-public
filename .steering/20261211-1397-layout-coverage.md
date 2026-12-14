# #1397 はみ出しの総当たりテストの書き忘れを検出する（2 本目）

- 目的: 新しい画面や、直した画面に総当たりテストが無いまま、マージされないようにする。
- 変更ファイル: `test/helpers/layout_coverage.dart`、`test/tool/layout_coverage_test.dart`、`test.yml`、`cicd.md`、`responsive-design-guidelines.md`
- 検証: `flutter test`、`LAYOUT_CHANGED_FILES` を指定した失敗の確認、PR の CI
- 完了条件: テストが無い新しい画面と、未テストの画面の変更で、テストが失敗する。
- 判断: 画面の一覧はルート定義の import から取る（手書きの一覧を増やさない）。テスト済みかは、`testLayoutMatrix` を使うテストの import から判定する。
- 判断: 変更の検出は PR の CI だけで行う。差分の取得に、マージコミットの親が要るため。
