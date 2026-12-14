# #1401 地図・QR・キーボード・ダイアログのはみ出しを patrol で補う（1 本目: 地図）

- 目的: Widget テストで開けない地図の画面を、文字サイズ最大（1.3 倍）で開き、はみ出しを見つける。
- 変更ファイル: `patrol_test/store_map_text_scale_test.dart`（新規）、`patrol_test/helpers/app_at_route.dart`（`textScale` 引数）
- 検証方法: `dart analyze`（済）。実機・エミュレータで `patrol test --target patrol_test/store_map_text_scale_test.dart`（未実施）。
- 完了条件: エミュレータで通る。吹き出しを開く操作が安定する。
- 決めたこと（#1401）: debug ビルドで走らせる。CI にエミュレータは載せない（手元実行）。
- 判断: 位置情報は拒否する。拒否すると地図の中心が東京駅丸の内店のマーカーになり、その位置をタップして吹き出しを開ける。
- 未確認: マーカーのタップ位置（中心の上 0〜32px を順に試す）。エミュレータで吹き出しが開かなければ、探索の範囲を直す。
- 追加（同じ PR）: `patrol_test/login_keyboard_text_scale_test.dart`。ログイン画面（認証不要）で、文字 1.3 倍・キーボードを開いた状態を見る。
- QR: 対象が無い。読み取り画面（`scan_qr.dart`）は全体がコメントアウトで、ルートも `mobile_scanner` も無い。表示側（`qr_flutter`、`e_ticket_use_in_store.dart`）は Widget テストで描画できるので #1400 で扱う。
- ダイアログの検出: 未着手。開く操作を画面ごとに足す設計が要り、コストが大きい（別 Issue 向き）。
