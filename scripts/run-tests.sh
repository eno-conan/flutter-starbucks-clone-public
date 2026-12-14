#!/usr/bin/env bash
# ============================================================================
# run-tests.sh: flutter test を実行し、失敗の要点だけを圧縮したダイジェストを出す。
#
# 目的（Issue #934 / 論点1）:
#   flutter test の標準出力は ok/ng が分かる程度で「何が NG だったか」が読み取りづらい。
#   --file-reporter で機械可読な JSON を併産し、tool/test_digest.dart で
#   「テスト名 / 位置 / Expected / Actual / スタック / 失敗分類」に圧縮する。
#   人間向けの expanded 出力（dart_test.yaml）はそのまま残る。
#
#   使い方:
#     bash scripts/run-tests.sh                          # 単体・Widget テスト
#     bash scripts/run-tests.sh integration_test/        # 統合テスト（要 実機/エミュレータ）
#     bash scripts/run-tests.sh test/provider            # 対象を絞る
#
#   出力:
#     build/reports/test.json    生の JSON レポート
#     build/reports/digest.md    失敗ダイジェスト（CI の artifact 用）
# ============================================================================
set -uo pipefail

cd "$(git rev-parse --show-toplevel)"

REPORT_DIR="build/reports"
REPORT="$REPORT_DIR/test.json"
DIGEST="$REPORT_DIR/digest.md"

# --- 実行コマンドの解決 ------------------------------------------------------
# 優先順位には理由がある:
#   1. .fvm/flutter_sdk  … .fvm/fvm_config.json が固定したバージョン。
#                           fvm が PATH に無くても使えるうえ、これが唯一
#                           「CI と同じバージョン」を保証する経路。
#   2. fvm 経由          … SDK が未取得でも fvm が解決してくれる。
#   3. PATH の flutter   … 最後の手段。固定バージョンと異なる可能性がある。
FVM_SDK_BIN=".fvm/flutter_sdk/bin"

if [ -x "$FVM_SDK_BIN/flutter" ]; then
  FLUTTER=("$FVM_SDK_BIN/flutter")
  DART=("$FVM_SDK_BIN/dart")
elif command -v fvm >/dev/null 2>&1; then
  FLUTTER=(fvm flutter)
  DART=(fvm dart)
elif command -v flutter >/dev/null 2>&1; then
  FLUTTER=(flutter)
  DART=(dart)
  # fvm は 3.x 以降 .fvmrc を使う。旧形式（.fvm/fvm_config.json）も残るため両方見る。
  PINNED=$(sed -n 's/.*"flutter" *: *"\([^"]*\)".*/\1/p' .fvmrc 2>/dev/null)
  if [ -z "$PINNED" ]; then
    PINNED=$(sed -n 's/.*"flutterSdkVersion" *: *"\([^"]*\)".*/\1/p' .fvm/fvm_config.json 2>/dev/null)
  fi
  CURRENT=$(flutter --version 2>/dev/null | sed -n 's/^Flutter \([0-9.]*\).*/\1/p')
  if [ -n "$PINNED" ] && [ -n "$CURRENT" ] && [ "$PINNED" != "$CURRENT" ]; then
    echo "⚠️  PATH の Flutter $CURRENT を使います。このリポジトリの固定は $PINNED です。" >&2
    echo "    バージョン差で解析・テスト結果がズレることがあります（fvm use を推奨）。" >&2
  fi
else
  echo "❌ flutter コマンドが見つかりません。次のいずれかを実行してください:" >&2
  echo "    - fvm install && fvm use --force   （fvm を使う場合）" >&2
  echo "    - Flutter SDK を導入して PATH を通す" >&2
  exit 127
fi

mkdir -p "$REPORT_DIR"
rm -f "$REPORT" "$DIGEST"

# --- テスト実行 --------------------------------------------------------------
echo "▶ ${FLUTTER[*]} test --file-reporter=json:$REPORT $*"
"${FLUTTER[@]}" test --file-reporter="json:$REPORT" "$@"
TEST_STATUS=$?

# --- ダイジェスト生成 --------------------------------------------------------
echo
echo "──────────────── 失敗ダイジェスト ────────────────"
"${DART[@]}" run tool/test_digest.dart "$REPORT" --out "$DIGEST"
DIGEST_STATUS=$?

if [ "$DIGEST_STATUS" -ne 0 ] && [ "$TEST_STATUS" -eq 0 ]; then
  # テストは通ったのにレポートを読めない = ハーネス側の不具合。見逃さない。
  echo "❌ ダイジェスト生成に失敗しました（テスト自体は成功）。" >&2
  exit "$DIGEST_STATUS"
fi

# テストの終了コードをそのまま返す（CI のゲートを壊さないため）
exit "$TEST_STATUS"
