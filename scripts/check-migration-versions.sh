#!/usr/bin/env bash
# マイグレーションの版（ファイル名の先頭の数字）が、重複していないことを確認する。
#
# 理由: Supabase は先頭の数字を schema_migrations の主キーにする。重複すると、
#       `supabase db push` が schema_migrations_pkey の重複で失敗する（実例: #1192）。
#
# 使い方:
#   bash scripts/check-migration-versions.sh [マイグレーションのディレクトリ]
#   （省略時は supabase_schema/supabase/migrations）
#
# 終了コード: 0=重複なし / 1=重複あり / 2=ディレクトリが無い
#
# 検出できるのは、チェックアウトした状態に含まれる重複だけ。別のブランチで作業中の
# マイグレーションとの重複は、そのブランチが main に入ったあとの、main を取り込んだ状態で見つかる。
set -euo pipefail

dir="${1:-supabase_schema/supabase/migrations}"

if [[ ! -d "$dir" ]]; then
  echo "マイグレーションのディレクトリが見つかりません: $dir" >&2
  exit 2
fi

# 先頭の数字だけを取り出して、重複しているものを探す（形式に合わないファイルは対象外）
duplicated_versions="$(
  { ls -1 "$dir" | grep -E '^[0-9]+_.*\.sql$' || true; } | cut -d_ -f1 | sort | uniq -d
)"

if [[ -z "$duplicated_versions" ]]; then
  echo "マイグレーションの版に重複はありません（$dir）"
  exit 0
fi

echo "マイグレーションの版が重複しています。どちらかの先頭の数字を、別の値に変更してください。" >&2
while IFS= read -r version; do
  echo "  版 ${version}:" >&2
  ls -1 "$dir" | grep -E "^${version}_" | sed 's/^/    - /' >&2
done <<< "$duplicated_versions"
exit 1
