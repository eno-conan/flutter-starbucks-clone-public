# ミューテーションテストの導入（#1411）

## 目的

テストの期待値が弱い箇所を、コードをわざと壊して見つける。

## 進め方の案

- 案 A（採用）: `dart_mutant` をグローバルに導入して使う。リポジトリの依存を増やさず、壊すのはコピー側だけ。
- 案 B: `mutation_test`。利用実績は多いが、手元のソースを直接書き換える。中断すると壊れたコードが残りうる。A が Windows や `flutter test` で動かないときに試す。
- 既存で同じ問題を解いている箇所: `.claude/rules/flutter/testing.md`「テストの質」（手で条件を反転させる）。

## 変更ファイル

- `.claude/skills/mutation-testing/`（追加）
- `.claude/rules/flutter/testing.md`（スキルへの参照）
- `test/` 配下（本物の穴を埋めるテスト）
- `docs/content/`（初回の結果）
- `.gitignore`（生成物）

## 検証方法

- 対象: `lib/utils/sanitization_utils.dart`、`lib/services/passkey_prompt_policy.dart`、`lib/services/mobile_order_pay/`、`lib/services/rewards/`
- テストを足した対象は、回し直して生き残りが減ることを確かめる。
- `flutter analyze` と `flutter test` の全体を通す。

## 完了条件

Issue #1411 の「完了条件」と同じ。

## 途中で変えた判断

- 別のクローンで回すことにした。`.fvm/flutter_sdk` のリンクがあると `dart_mutant` はコピーを作れず、案 A の採用理由だった「壊すのはコピー側だけ」が成り立たず、手元のソースを直接書き換えるため。
- 会話注文まわりの仕分けは、別の Issue に分けた。差分が小さいうちにレビューするため。
- 図の雛形は取り込まなかった。
