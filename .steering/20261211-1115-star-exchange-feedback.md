# #1115 スター交換の結果を利用者に伝える

- 目的: 交換の成功・失敗が分かり、二重に交換できず、交換後の残高が表示される。
- 変更ファイル: `star_reward_exchange/`（画面・ダイアログ）、`star_aggregations_repository.dart`（RPC の呼び出しを移して、テストで差し替える）、設計書 0007、`main_test.dart`
- 検証: `main_test.dart`（成功・失敗・処理中）、`flutter test`、`dart analyze`
- 完了条件: Issue #1115 の「やること」1〜4（1 の `p_order_id = null` は対応済みだった）
- 判断: 失敗の文言は原因で分けず 1 種類にする。通信が切れた場合は交換済みの可能性があるので、確認を促す。
