# 仮会員登録機能 概要仕様書

## 1. 概要

- Starbucks クローンアプリの、仮会員登録（Pre Sign Up）機能の仕様書。
- ユーザーがメールアドレスを入力し、利用規約に同意すると、仮会員登録メールを受信できる。

## 2. 主要コンポーネント

### 2.1 ファイル構成

```
lib/screens/starbucks_user_side/signup_pre/
├── pre_signup.dart              // メインの仮会員登録画面
└── pre_signup_completion.dart   // 登録完了画面
```

### 2.2 関連ファイル

```
lib/core/models/
└── pre_signup_user.dart         // 仮会員データモデル

lib/constants/
├── supabase_tables.dart        // テーブル名定数
└── supabase_rpcs.dart          // RPC関数名定数
```

### 2.3 メインクラス

| クラス名 | 役割 | ファイル |
|---------|------|---------|
| `PreSignUp` | 新規会員登録の仮登録メール送信フォーム | pre_signup.dart |
| `_Header` | ページヘッダー表示 | pre_signup.dart |
| `_Form` | メール入力フォーム | pre_signup.dart |
| `_FormState` | フォーム状態管理 | pre_signup.dart |
| `_ButtonSendEmail` | メール送信ボタン | pre_signup.dart |

## 3. 機能概要

### 3.1 画面フロー

1. **メールアドレス入力**
    - リアルタイムバリデーション機能
    - 正規表現による形式チェック

2. **利用規約同意**
    - チェックボックスによる同意確認
    - フォーム有効化条件

3. **重複チェック**
    - データベースでの既存メール確認
    - 重複時はエラーダイアログ表示

4. **仮登録処理**
    - Edge Function `createPreSignupUser` の呼び出し（トークンの生成・保存・メール送信はサーバー側）

### 3.2 バリデーション機能

#### メールアドレス検証
```dart
bool _isEmailValid(String email) {
  return RegExp(r'^.+@.+\..+$').hasMatch(email);
}
```

#### フォーム有効性判定
- メールアドレス形式が正しい
- 利用規約に同意している
- 上記両方を満たす場合にボタンが有効化

### 3.3 トークン生成機能

- トークンは、アプリでは生成しない。Edge Function `createPreSignupUser` がサーバー側で生成し、メールにだけ載せる。
- アプリが送るのは、メールアドレスだけ。
- 生成方式（文字種・長さ・乱数）は、[設計書 0004: 会員登録](../../design/0004-member-registration.md) の 3.2 を参照。

## 4. データベース連携

### 4.1 使用テーブル
- `pre_signup_users`: 仮会員情報格納テーブル。アプリからは直接読み書きせず、Edge Function 経由でのみ操作する（`PreSignupRepository`）。

### 4.2 使用する Edge Function

- `checkEmailExists`: メールアドレスの重複チェック
- `createPreSignupUser`: 仮会員の登録（トークンの生成・保存・メール送信）

### 4.3 データフロー

1. **重複チェック**

    ```dart
    final response = await preSignupRepository.checkEmailExists(email);
    ```

2. **仮会員の登録**

    ```dart
    final response = await preSignupRepository.insertPreSignupUser(email);
    ```

## 5. UI/UX設計

### 5.1 レスポンシブ対応
- `resizeToAvoidBottomInset: false`: キーボード表示時の画面調整
- SafeArea対応によるノッチ・ホームバー対応

### 5.2 視覚的フィードバック
- リアルタイムフォーム更新
- ローディングインジケータ表示
- エラーダイアログ表示

### 5.3 アクセシビリティ
- フォーム要素への適切なラベル設定
- エラーメッセージの明確な表示

## 6. エラーハンドリング

### 6.1 入力検証エラー
- 不正なメールアドレス形式
- 利用規約未同意

### 6.2 データベースエラー
- 既存メールアドレス重複
- ネットワーク接続エラー
- サーバーエラー

### 6.3 エラー表示方式
```dart
void _showAlreadyInputRegisteredEmailAddressDialog(BuildContext context) {
  showDialog<void>(
    context: context,
    builder: (BuildContext context) => Dialog(/* ... */),
  );
}
```

## 7. セキュリティ考慮事項

### 7.1 データ保護
- トークンをサーバー側で生成し、メールにだけ載せる（アプリには渡さない）
- メールアドレスの適切な検証

### 7.2 入力値検証
- フロントエンド・バックエンド双方での検証
- SQLインジェクション対策（ParameterizedQuery使用）

## 8. パフォーマンス

### 8.1 最適化項目
- リアルタイムバリデーションの適切な間隔
- 不要な再描画の抑制（`setState`の最適化）

### 8.2 レスポンス性能
- データベースクエリの最適化
- 非同期処理による UI の応答性維持

## 9. 技術スタック

| 技術 | 用途 |
|------|------|
| Flutter | UIフレームワーク |
| Supabase | バックエンドサービス |
| Go Router | ナビゲーション管理 |

## 10. 関連ドキュメント

- [設計書 0004: 会員登録](../../design/0004-member-registration.md)
- [UI仕様書](./ui-specification.md)

## 11. 変更履歴

| 日付 | 変更内容 | 担当者 |
|------|---------|--------|
| 2025-09-23 | 初版作成 | （記録なし） |
| 2025-09-23 | トークン生成関数名修正対応 | PR #258 |
| 2026-11-29 | 現行実装に合わせて修正（トークン生成・重複チェック・仮登録をサーバー側の Edge Function に。#1100） | Claude Code |
| 2025-09-23 | ドキュメンテーションコメント簡素化対応 | PR #266 |