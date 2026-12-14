#!/usr/bin/env bash
# ============================================================================
# sandbox.sh: OpenShell のサンドボックスで Claude Code を動かす定型手順（Issue #1042）
#
# 実機で通った流れ（Issue #1035）を、繰り返し使える形にしたもの:
#   イメージ作成 → 認証情報の登録 → 持ち込み → 壁の中で作業 → 取り出し → 後始末
#
#   bash scripts/openshell/sandbox.sh build [--claude-version <版>]
#   bash scripts/openshell/sandbox.sh setup [--auth api-key|oauth] [--provider <名前>]
#   bash scripts/openshell/sandbox.sh start <ディレクトリ> [名前] [--provider <名前>] [--include <相対パス>]...
#   bash scripts/openshell/sandbox.sh pull [名前]
#   bash scripts/openshell/sandbox.sh status
#   bash scripts/openshell/sandbox.sh clean [名前]
#
# 実行場所: Linux / WSL2 の Ubuntu（OpenShell CLI と Docker が動く側）。クラウドのセッションでは動かない。
# 前提: openshell（ゲートウェイに接続済み）と docker。
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

IMAGE="${OPENSHELL_CLAUDE_IMAGE:-openshell-claude:latest}"
# イメージに入っている Claude Code は自動では更新されない。この日数より古いイメージは、start と status で作り直しを促す
IMAGE_MAX_AGE_DAYS=14
# 認証方式の既定。API キー（従量課金。公式の前提で、規約上のグレーがない）。
# サブスクリプションのトークンは --auth oauth で選べる（Issue #1043 で動作確認済みだが、規約上グレー）
DEFAULT_AUTH="api-key"
API_KEY_PROVIDER="work-claude"
OAUTH_PROVIDER="work-claude-oauth"
API_KEY_PROFILE_FILE="$SCRIPT_DIR/claude-code.provider.yaml"
OAUTH_PROFILE_FILE="$SCRIPT_DIR/claude-code-oauth.provider.yaml"
# HOME は /sandbox。プロジェクトはサブディレクトリに置く（~/.claude とプロジェクトの .claude を重ねないため）
SANDBOX_WORKDIR="/sandbox/work"
# 持ち込む対象。リポジトリのルートからの相対パスで、これ以外は上げない
ALLOWLIST=(lib test .claude CLAUDE.md AGENTS.md pubspec.yaml)
# サンドボックス名の最大長。実機の OpenShell が "name exceeds maximum length (30 > 19)" と拒否した値
SANDBOX_NAME_MAX=19
# XDG の仕様どおり、相対パスの XDG_STATE_HOME は無視する（cwd 次第で状態の置き場が変わるのを防ぐ）
STATE_BASE="${XDG_STATE_HOME:-}"
case "$STATE_BASE" in
  /*) ;;
  *) STATE_BASE="$HOME/.local/state" ;;
esac
STATE_DIR="$STATE_BASE/openshell-claude-sandbox"

die() { printf '❌ %s\n' "$*" >&2; exit 1; }
warn() { printf '⚠️  %s\n' "$*" >&2; }
info() { printf '%s\n' "$*"; }

need() {
  command -v "$1" >/dev/null 2>&1 || die "$1 が見つかりません。$2"
}

# 認証方式ごとの設定を AUTH_* に入れる（プロファイルの ID とファイル、キーを渡す環境変数、入力の案内、既定のプロバイダ名）
set_auth() {
  case "$1" in
    api-key)
      AUTH_PROFILE_ID="claude-code"
      AUTH_PROFILE_FILE="$API_KEY_PROFILE_FILE"
      AUTH_ENV_NAME="ANTHROPIC_API_KEY"
      AUTH_LABEL="Anthropic API キー（従量課金）"
      AUTH_PROVIDER="$API_KEY_PROVIDER"
      ;;
    oauth)
      AUTH_PROFILE_ID="claude-code-oauth"
      AUTH_PROFILE_FILE="$OAUTH_PROFILE_FILE"
      AUTH_ENV_NAME="CLAUDE_CODE_OAUTH_TOKEN"
      AUTH_LABEL="claude setup-token で発行したトークン（サブスクリプション）"
      AUTH_PROVIDER="$OAUTH_PROVIDER"
      ;;
    *) die "--auth は api-key か oauth です: $1" ;;
  esac
}

# サンドボックス由来（信頼できない）の文字列から端末制御文字を落とす。\r や ESC で表示を偽装されないため。
# タブと改行は残す。UTF-8 の C1 制御文字（U+0080-009F）と、表示の向きを変える文字（U+2028-202E、U+2066-2069）も落とす。
# 1 回の置換だと \xc2\xc2\x9b\x9b のように、除去の後でつながって復活するので、変わらなくなるまで繰り返す
sanitize() {
  LC_ALL=C tr -d '\000-\010\013-\037\177' \
    | LC_ALL=C sed ':a;s/\xc2[\x80-\x9f]\|\xe2\x80[\xa8-\xae]\|\xe2\x81[\xa6-\xa9]//;ta'
}

# DNS-1123 ラベル。状態ファイルのパスにも使うので、パス区切りなどを通さない役目も兼ねる
valid_name() {
  [[ "$1" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]
}

usage() {
  cat <<'EOF'
使い方: bash scripts/openshell/sandbox.sh <サブコマンド> [引数]

  build [--claude-version <版>]
      イメージを作る。既定は Claude Code の最新（その場合はキャッシュを使わず作り直す）。
      イメージ内の Claude Code は自動では更新されないので、14 日を目安に、引数なしで build し直す。
      動作中のサンドボックスは古いまま。新しく start したものから新しい版になる。
      作成後に node / claude / USER / WORKDIR / iproute2 / jq と、プロファイルの binaries との一致を確認する。
  setup [--auth api-key|oauth] [--provider <名前>]
      プロファイルの取り込み（あれば更新）と、プロバイダの作成（あれば認証情報の入れ替え）。
      キーは対話端末で入力する（表示されず、引数にも履歴にも残らない）。
      --auth api-key（既定）: Anthropic Console の API キー（従量課金）。プロバイダ名の既定は work-claude。
        推奨: このために作った専用 workspace のキーに、支出上限をつける。
      --auth oauth: サブスクリプション。claude setup-token で発行したトークンを使う。プロバイダ名の既定は work-claude-oauth。
        OpenShell のプロファイルは自作で、保証はない。ゲートウェイの保管とプロキシの差し替えは規約上グレー（違反の影響は
        アカウントに及びうる）。個人利用に限り、共有せず、無人の長時間実行は避ける。動作確認は Issue #1043。
        「Claude Code 本体にだけ渡す」は約束で、サンドボックス内の claude の子プロセス（curl など）も同じトークンで届く。
        外部由来のコードを動かしたら、トークンは漏れた前提で失効して発行し直す。OpenShell 専用に 1 つだけ発行する（約 1 年有効）。
        失効は claude.ai の Settings > Claude Code > 認可トークン（スコープが user:inference だけの行）。
      どちらも、サンドボックス内のエージェントは api.anthropic.com をその認証情報で呼べる。また、攻撃者自身のキーを付けて
      api.anthropic.com へソースを送る経路は、ポリシーでは塞げない（通信先を絞っても残る）。
      API キーとサブスクリプションのプロバイダは、同じサンドボックスに付けない（claude -p は ANTHROPIC_API_KEY を優先する）。
  start <ディレクトリ> [名前] [--provider <名前>] [--include <相対パス>]...
      プロバイダは、--provider で指定しなければ work-claude、無ければ work-claude-oauth。
      --include: その回だけ、許可リストに足す（リポジトリのルートからの相対パス。繰り返せる。例: --include docs/content/claude）。
        使える文字は英数字と . _ - / だけ。.. と . と .git（大文字小文字を問わない）は含められず、途中にシンボリックリンクがあるか、
        範囲の中に .git（入れ子の Git リポジトリ）があれば拒否する。追跡されていない .gitignore 済みのファイルは上がらないが、
        追跡済みの鍵・google-services.json・key.properties・.env* は上がる。足す前に git ls-files -co --exclude-standard -- <パス> で確認する。
        pull は、足した範囲も diff の対象にし、その外にできたものは警告する。.githooks・scripts・.devcontainer などを足したときは、
        start で注意を出し、pull の変更の強調にも含める。
      イメージが 14 日より古ければ、build し直すよう警告する（止めはしない）。
      許可リスト（lib / test / .claude / CLAUDE.md / AGENTS.md / pubspec.yaml）だけを持ち込み、
      サンドボックスのシェルに入る。入ったら: cd /sandbox/work && claude
      ディレクトリは Git のルートで、/mnt/ 配下でないこと。名前は省略すると claude-<ディレクトリ名>（19 文字以内に切る）。
      注意: 上がらないのは .gitignore 済みのファイルだけ。追跡済み、または未追跡で ignore されていない
      秘密（.env、鍵、settings.local.json など）は上がる。start の前に git ls-files -co --exclude-standard で確認する。
  pull [名前]
      サンドボックスから取り出して、持ち込んだ時点の内容と diff を表示する。取り込みは人が行う。
  status
      ゲートウェイ・サンドボックス・プロバイダ・イメージ（Claude Code の版と、作ってからの日数）・状態ファイルを表示する。
  clean [名前]
      サンドボックスと一時ファイルを削除する。名前を省略すると、start で作ったものすべて。

環境変数: OPENSHELL_CLAUDE_IMAGE（イメージ名。既定 openshell-claude:latest）

注意: シェルを exit するとサンドボックスは Completed になり、pull が使えなくなる。
      切断は Ctrl-P → Ctrl-Q。
EOF
}

# ---------------------------------------------------------------------------
# build
# ---------------------------------------------------------------------------
# イメージを作ってからの経過日数。取れなければ何も出力しない（呼び出し側は空なら無視する）
image_age_days() {
  local created created_at
  created=$(docker image inspect --format '{{.Created}}' "$IMAGE" 2>/dev/null) || return 0
  created_at=$(date -d "$created" +%s 2>/dev/null) || return 0
  printf '%s\n' $(( ($(date +%s) - created_at) / 86400 ))
}

# イメージが IMAGE_MAX_AGE_DAYS より古ければ警告する（止めはしない）
warn_if_image_old() {
  local age
  age=$(image_age_days)
  [[ "$age" =~ ^[0-9]+$ ]] || return 0
  if [ "$age" -gt "$IMAGE_MAX_AGE_DAYS" ]; then
    warn "イメージは ${age} 日前に作られました（目安は ${IMAGE_MAX_AGE_DAYS} 日以内）。Claude Code を更新するには、bash scripts/openshell/sandbox.sh build で作り直してください"
  fi
}

# "キー=値" の行から、先頭の 1 行の値だけを取り出す
field() {
  printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -n 1 | sanitize
}

# プロファイル $1 の `binaries: [a, b]` の要素のどれかが $2 と完全一致するか（コメント行や部分一致は数えない）
profile_has_binary() {
  local line entry
  line=$(sed -n 's/^binaries:[[:space:]]*\[\(.*\)\].*/\1/p' "$1")
  local entries=()
  IFS=',' read -ra entries <<<"$line"
  for entry in ${entries[@]+"${entries[@]}"}; do
    entry="${entry#"${entry%%[![:space:]]*}"}"
    entry="${entry%"${entry##*[![:space:]]}"}"
    [ "$entry" = "$2" ] && return 0
  done
  return 1
}

cmd_build() {
  local version="latest"
  while [ $# -gt 0 ]; do
    case "$1" in
      --claude-version)
        [ $# -ge 2 ] || die "--claude-version には値が必要です"
        version="$2"
        shift 2
        ;;
      -h | --help) usage; exit 0 ;;
      *) die "不明な引数: $1" ;;
    esac
  done
  [[ "$version" =~ ^[A-Za-z0-9._-]+$ ]] || die "Claude Code の版の形式が不正です: $version"
  need docker "Docker Desktop（WSL 2 統合）か Docker Engine を入れてください"

  # latest はビルド引数が同じなので、キャッシュが効くと古い版のままになる
  local cache_flag=()
  [ "$version" = "latest" ] && cache_flag=(--no-cache)

  info "イメージを作ります: $IMAGE（Claude Code: $version）"
  docker build --pull ${cache_flag[@]+"${cache_flag[@]}"} \
    --build-arg "CLAUDE_CODE_VERSION=$version" \
    -t "$IMAGE" -f "$SCRIPT_DIR/Dockerfile" "$SCRIPT_DIR"

  # 取得したばかりのコードを OpenShell の壁の外で動かすので、通信と権限を落として実行する
  local out
  out=$(docker run --rm --network none --cap-drop ALL --security-opt no-new-privileges \
    --entrypoint sh "$IMAGE" -c '
    node --version >/dev/null && claude --version >/dev/null || exit 1
    printf "node=%s\n" "$(node --version)"
    printf "claude=%s\n" "$(claude --version)"
    printf "claude_real=%s\n" "$(readlink -f "$(command -v claude)")"
    printf "uid=%s\n" "$(id -u)"
    printf "cwd=%s\n" "$(pwd)"
    printf "ip=%s\n" "$(command -v ip || true)"
    printf "jq=%s\n" "$(command -v jq || true)"
  ') || die "イメージの検証コマンドが失敗しました（claude か node が動きません）"

  # イメージの中身（まだ信頼していないコードの出力）なので、1 項目 1 行に絞り、制御文字を落としてから使う
  local node claude real uid cwd ip jq_path
  node=$(field "$out" node)
  claude=$(field "$out" claude)
  real=$(field "$out" claude_real)
  uid=$(field "$out" uid)
  cwd=$(field "$out" cwd)
  ip=$(field "$out" ip)
  jq_path=$(field "$out" jq)

  info "node:        $node"
  info "claude:      $claude"
  info "claude の実体: $real"
  info "USER の uid:  $uid"
  info "WORKDIR:     $cwd"

  local failed=0 major
  major="${node#v}"
  major="${major%%.*}"
  if ! [[ "$major" =~ ^[0-9]+$ ]] || [ "$major" -lt 24 ]; then
    warn "Node が 24 未満です: $node"; failed=1
  fi
  if [ "$uid" = "0" ] || [ -z "$uid" ]; then
    warn "USER が root です（OpenShell は非 root の USER を求めます）"; failed=1
  fi
  if [ "$cwd" != "/sandbox" ]; then
    warn "WORKDIR が /sandbox ではありません: $cwd"; failed=1
  fi
  if [ -z "$ip" ]; then
    warn "ip コマンドがありません（iproute2）"; failed=1
  fi
  if [ -z "$jq_path" ]; then
    warn "jq がありません（.claude/hooks/ が依存します）"; failed=1
  fi
  local profile_file
  for profile_file in "$API_KEY_PROFILE_FILE" "$OAUTH_PROFILE_FILE"; do
    if [ -z "$real" ] || ! profile_has_binary "$profile_file" "$real"; then
      warn "claude の実体のパスが、${profile_file##*/} の binaries に含まれていません: $real"
      warn "このままだと claude の通信は拒否されます。binaries を実体のパスに直して、setup をやり直してください"
      failed=1
    fi
  done
  [ "$failed" -eq 0 ] || die "イメージの検証に失敗しました（イメージ自体は作成済み: $IMAGE）"
  info "✅ イメージを作成し、検証しました: $IMAGE"
}

# ---------------------------------------------------------------------------
# setup
# ---------------------------------------------------------------------------
# 取り込み（import）は新規作成専用。同じ ID があるときは、export した resource_version を付けて update する
import_profile() {
  local err current rv tmpdir tmp
  if err=$(openshell provider profile import -f "$AUTH_PROFILE_FILE" 2>&1); then
    info "✅ プロファイル $AUTH_PROFILE_ID を取り込みました"
    return 0
  fi
  if ! current=$(openshell provider profile export "$AUTH_PROFILE_ID" 2>/dev/null); then
    die "プロファイルの取り込みに失敗しました:"$'\n'"$err"
  fi
  rv=$(printf '%s\n' "$current" | sed -n 's/^resource_version:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1)
  [ -n "$rv" ] || die "既存のプロファイルから resource_version を取得できませんでした。取り込みのエラー:"$'\n'"$err"

  # OpenShell はファイルの形式を拡張子（.yaml / .yml / .json）で判定する。拡張子の無い mktemp のファイルは
  # "unsupported provider profile file format" で拒否される（実機で確認）ので、一時ディレクトリの中に .yaml で作る
  tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/openshell-claude-profile.XXXXXX")
  tmp="$tmpdir/${AUTH_PROFILE_ID}.yaml"
  if ! awk -v rv="$rv" '{ print } /^id:/ { print "resource_version: " rv }' "$AUTH_PROFILE_FILE" >"$tmp"; then
    rm -rf "$tmpdir"
    die "更新用のプロファイルを作れませんでした"
  fi
  if ! err=$(openshell provider profile update "$AUTH_PROFILE_ID" -f "$tmp" 2>&1); then
    rm -rf "$tmpdir"
    die "プロファイルの更新に失敗しました:"$'\n'"$err"
  fi
  rm -rf "$tmpdir"
  info "✅ 既存のプロファイル $AUTH_PROFILE_ID を更新しました（resource_version: $rv）"
}

cmd_setup() {
  local auth="$DEFAULT_AUTH" provider=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --auth)
        [ $# -ge 2 ] || die "--auth には api-key か oauth が必要です"
        auth="$2"
        shift 2
        ;;
      --provider)
        [ $# -ge 2 ] || die "--provider には名前が必要です"
        provider="$2"
        shift 2
        ;;
      -h | --help) usage; exit 0 ;;
      *) die "不明な引数: $1" ;;
    esac
  done

  set_auth "$auth"
  [ -n "$provider" ] || provider="$AUTH_PROVIDER"
  local env_name="$AUTH_ENV_NAME" label="$AUTH_LABEL"
  if [ "$auth" = "oauth" ]; then
    warn "OpenShell のプロファイルは自作で保証はなく、ゲートウェイの保管とプロキシの差し替えは規約上グレーです（影響はアカウントに及びうる）。"
    warn "個人利用に限り、共有せず、無人の長時間実行は避けてください。外部由来のコードを動かしたら、トークンは失効して発行し直します。"
    warn "OpenShell 専用に 1 つだけ発行し（約 1 年有効）、失効は claude.ai の Settings > Claude Code > 認可トークン（user:inference だけの行）です。"
  fi
  valid_name "$provider" || die "プロバイダ名は小文字英数字とハイフンだけです: $provider"
  need openshell "公式の install.sh で導入してください（.devcontainer/README.md の OpenShell の節）"
  [ -f "$AUTH_PROFILE_FILE" ] || die "プロファイルが見つかりません: $AUTH_PROFILE_FILE"
  [ -t 0 ] || die "キーの入力には対話端末が必要です"

  openshell status >/dev/null 2>&1 || die "OpenShell のゲートウェイに繋がりません。openshell status で確認してください"

  import_profile

  # bash -x で実行されても、キーがトレースに出ないようにする
  set +x
  local secret
  read -rsp "$label を入力してください（表示されません）: " secret
  printf '\n' >&2
  if [ -z "$secret" ]; then
    unset secret
    die "入力が空です"
  fi

  local action="create" done_label="作成" rc=0
  if openshell provider get "$provider" >/dev/null 2>&1; then
    action="update"
    done_label="更新"
    warn "プロバイダ $provider は既にあります。認証情報だけを入れ替えます（認証方式を変えるときは、先に openshell provider delete $provider）"
  fi

  # キーは子プロセスの環境変数としてだけ渡す（引数には載せない）。プロファイルが拾う Anthropic 系の認証用の変数は、
  # 入力したもの以外を見せない（--from-existing が読むのはプロファイルの env_vars だけ）。
  # サブシェルなので、終了すれば環境からも消える
  (
    unset ANTHROPIC_API_KEY CLAUDE_API_KEY CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_AUTH_TOKEN
    export "$env_name=$secret"
    if [ "$action" = "create" ]; then
      openshell provider create --name "$provider" --type "$AUTH_PROFILE_ID" --from-existing
    else
      openshell provider update "$provider" --from-existing
    fi
  ) || rc=$?
  unset secret

  if [ "$rc" -ne 0 ]; then
    if [ "$action" = "update" ]; then
      die "プロバイダの更新に失敗しました（provider update --from-existing が通るかは 0.1.4 で未確認）。openshell provider delete $provider してから、もう一度 setup を実行してください"
    fi
    die "プロバイダの作成に失敗しました"
  fi
  info "✅ プロバイダ $provider を${done_label}しました（認証方式: $auth）"
  info "   次: bash scripts/openshell/sandbox.sh start <ディレクトリ>"
}

# ---------------------------------------------------------------------------
# start
# ---------------------------------------------------------------------------
# 付けるプロバイダを決める。--provider があればそれ。無ければ既定の認証方式のプロバイダ、それが無ければもう一方。
# API キーとサブスクリプションの両方を同じサンドボックスに付けない（claude -p は ANTHROPIC_API_KEY を優先するため）。
# 出力は選んだプロバイダ名だけ（呼び出し側で $(...) に取り込む）
pick_provider() {
  local given="$1" first second p
  if [ -n "$given" ]; then
    openshell provider get "$given" >/dev/null 2>&1 || die "プロバイダ $given がありません。先に setup を実行してください"
    printf '%s\n' "$given"
    return 0
  fi
  if [ "$DEFAULT_AUTH" = "api-key" ]; then
    first="$API_KEY_PROVIDER"; second="$OAUTH_PROVIDER"
  else
    first="$OAUTH_PROVIDER"; second="$API_KEY_PROVIDER"
  fi
  for p in "$first" "$second"; do
    if openshell provider get "$p" >/dev/null 2>&1; then
      printf '%s\n' "$p"
      return 0
    fi
  done
  die "プロバイダがありません（$first / $second）。先に setup を実行してください"
}

# --include の相対パスを検査し、正規化した形（先頭の ./ と末尾の / を除く）を出力する。不正なら何も出さずに失敗する。
# リポジトリのルートからの相対パスで、英数字と . _ - / だけ。.. と . と .git は含められない
normalize_include() {
  local p="$1"
  p="${p#./}"
  p="${p%/}"
  [[ "$p" =~ ^[A-Za-z0-9._][A-Za-z0-9._/-]*$ ]] || return 1
  # .git は、大文字小文字を区別しないファイルシステム（macOS など）の .GIT も拒否する
  case "/$(printf '%s' "$p" | tr 'A-Z' 'a-z')/" in
    */../* | */./* | *//* | */.git/*) return 1 ;;
  esac
  printf '%s\n' "$p"
}

# ホストで実行・解釈されうる設定の名前か（コミットのフック、CI、devcontainer、エディタ、MCP、ビルド）。--include で足したときの注意に使う
is_exec_sensitive() {
  case "$1" in
    .githooks | .githooks/* | .github | .github/* | .devcontainer | .devcontainer/* | .vscode | .vscode/* | .mcp.json \
      | scripts | scripts/* | android | android/* | ios | ios/* | analysis_options.yaml | Makefile)
      return 0
      ;;
  esac
  return 1
}

# 持ち込み先の親ディレクトリ。OpenShell はディレクトリの名前を保って宛先の下に置くので、
# docs/content/claude は /sandbox/work/docs/content の下に置く（lib なら /sandbox/work の下）
upload_dest() {
  local parent
  parent=$(dirname -- "$1")
  if [ "$parent" = "." ]; then
    printf '%s\n' "$SANDBOX_WORKDIR"
  else
    printf '%s/%s\n' "$SANDBOX_WORKDIR" "$parent"
  fi
}

# パスの途中（自分自身と親）にシンボリックリンクがあれば失敗する。リンクの向き先がリポジトリの外なら、外のファイルを上げてしまうため
path_has_symlink() {
  local root="$1" rel="$2" acc="" part
  local parts=()
  IFS='/' read -ra parts <<<"$rel"
  for part in "${parts[@]}"; do
    acc="${acc:+$acc/}$part"
    [ ! -L "$root/$acc" ] || return 0
  done
  return 1
}

cmd_start() {
  local provider="" dir="" name=""
  local includes=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --provider)
        [ $# -ge 2 ] || die "--provider には名前が必要です"
        provider="$2"
        shift 2
        ;;
      --include)
        [ $# -ge 2 ] || die "--include にはリポジトリのルートからの相対パスが必要です"
        includes+=("$2")
        shift 2
        ;;
      -h | --help) usage; exit 0 ;;
      -*) die "不明な引数: $1" ;;
      *)
        if [ -z "$dir" ]; then dir="$1"
        elif [ -z "$name" ]; then name="$1"
        else die "引数が多すぎます: $1"
        fi
        shift
        ;;
    esac
  done
  [ -n "$dir" ] || die "使い方: bash scripts/openshell/sandbox.sh start <ディレクトリ> [名前]"
  [ -z "$provider" ] || valid_name "$provider" || die "プロバイダ名は小文字英数字とハイフンだけです: $provider"
  need openshell "公式の install.sh で導入してください"
  need docker "Docker Desktop（WSL 2 統合）か Docker Engine を入れてください"
  need git "git を入れてください"

  [ -d "$dir" ] || die "ディレクトリではありません: $dir"
  local src top
  src=$(cd -- "$dir" && pwd -P)
  case "$src" in
    /mnt | /mnt/*) die "/mnt/ 配下（Windows 側のドライブ）は拒否します。WSL2 のホーム配下に置いてください: $src" ;;
  esac
  [[ "$src" != *:* ]] || die "パスに ':' を含むディレクトリは、--upload の書式と衝突するため使えません: $src"
  top=$(git -C "$src" rev-parse --show-toplevel 2>/dev/null) \
    || die "Git の作業ツリーではありません。.gitignore による絞り込みが効かないため拒否します: $src"
  top=$(cd -- "$top" && pwd -P)
  [ "$top" = "$src" ] || die "リポジトリのルートを指定してください: $top"

  local items=() item
  for item in "${ALLOWLIST[@]}"; do
    if [ -L "$src/$item" ]; then
      warn "シンボリックリンクなので持ち込みません: $item"
    elif [ -e "$src/$item" ]; then
      items+=("$item")
    fi
  done
  # --include: その回だけ、許可リストに足す。許可リストと同じく、.gitignore 済みのファイルは上がらない
  local inc norm inc_items=()
  for inc in ${includes[@]+"${includes[@]}"}; do
    norm=$(normalize_include "$inc") \
      || die "--include の値が不正です（リポジトリのルートからの相対パス。英数字と . _ - / だけで、.. と . と .git は含められない）: $inc"
    [ -e "$src/$norm" ] || die "--include のパスがありません: $norm"
    if path_has_symlink "$src" "$norm"; then
      die "--include のパスにシンボリックリンクが含まれています（向き先が外のファイルかもしれないため拒否します）: $norm"
    fi
    # 許可リストや、前に指定したものと同じなら、二重に上げない
    # （同じもの、または、すでに足したものの中にあるものは、二重に上げない）
    local dup=0 existing
    for existing in ${items[@]+"${items[@]}"}; do
      if [ "$existing" = "$norm" ] || [[ "$norm" == "$existing"/* ]]; then
        dup=1
      fi
    done
    [ "$dup" -eq 0 ] || continue
    inc_items+=("$norm")
    items+=("$norm")
  done
  [ "${#items[@]}" -gt 0 ] || die "持ち込む対象がありません（許可リスト: ${ALLOWLIST[*]}）"

  # 範囲の中に .git（入れ子の Git リポジトリやサブモジュール）があると、.git や .gitignore 済みのファイルまで丸ごと上がる
  # （OpenShell の upload はディレクトリの中を再帰する）。.git の中のリモート URL にトークンが入っていることもあるので拒否する
  for item in "${items[@]}"; do
    if [ -n "$(find "$src/$item" -iname .git -print -quit 2>/dev/null)" ]; then
      die "持ち込む範囲の中に .git があります（入れ子の Git リポジトリやサブモジュールは、.git まで上がるため拒否します）: $item"
    fi
  done
  # ホストで実行・解釈されうる設定を足したら、取り込みのときに見落とさないよう、先に注意を出す
  for item in ${inc_items[@]+"${inc_items[@]}"}; do
    if is_exec_sensitive "$item"; then
      warn "--include $item は、ホストで実行・解釈されうる設定です（コミットのフック、CI、devcontainer、ビルド、MCP など）。pull の diff を必ず読み、取り込むときは内容を確認してください"
    fi
  done

  if [ -z "$name" ]; then
    name="claude-$(basename -- "$src" | tr 'A-Z_.' 'a-z--' | tr -cd 'a-z0-9-')"
    name="${name:0:SANDBOX_NAME_MAX}"
    name="${name%-}"
  fi
  valid_name "$name" && [ "${#name}" -le "$SANDBOX_NAME_MAX" ] \
    || die "サンドボックス名は小文字英数字とハイフンだけで、${SANDBOX_NAME_MAX} 文字以内です（${#name} 文字）: $name"

  docker image inspect "$IMAGE" >/dev/null 2>&1 || die "イメージ $IMAGE がありません。先に build を実行してください"
  warn_if_image_old
  provider=$(pick_provider "$provider")
  case "$provider" in
    "$OAUTH_PROVIDER") info "プロバイダ: $provider（サブスクリプションのトークン）" ;;
    "$API_KEY_PROVIDER") info "プロバイダ: $provider（API キー・従量課金）" ;;
    *) info "プロバイダ: $provider" ;;
  esac
  if openshell sandbox get "$name" >/dev/null 2>&1; then
    die "サンドボックス $name は既にあります。別の名前を指定するか、clean $name で消してください"
  fi

  # 中断しても clean できるよう、作る前に記録する
  mkdir -p "$STATE_DIR"
  chmod 700 "$STATE_DIR"
  printf '%s\n' "$src" >"$STATE_DIR/$name.src"
  # --include の記録（pull が、持ち込んだ範囲を知るために使う）。無ければ前回の古い記録を消す
  rm -f "$STATE_DIR/$name.inc"
  if [ "${#inc_items[@]}" -gt 0 ]; then
    printf '%s\n' "${inc_items[@]}" >"$STATE_DIR/$name.inc"
  fi

  local args=(sandbox create --name "$name" --from "$IMAGE" --provider "$provider")
  for item in "${items[@]}"; do
    args+=(--upload "$src/$item:$(upload_dest "$item")")
  done

  info "サンドボックス $name を作ります（持ち込み: ${items[*]}）"
  info "  入ったら:  cd $SANDBOX_WORKDIR && claude"
  info "  切断:      Ctrl-P → Ctrl-Q（exit するとサンドボックスは Completed になり、pull できません）"
  info "  別端末で:  bash scripts/openshell/sandbox.sh pull $name"
  info ""
  local rc=0
  openshell "${args[@]}" || rc=$?

  info ""
  if [ "$rc" -eq 0 ]; then
    info "次の手順: bash scripts/openshell/sandbox.sh pull $name  →  確認後  bash scripts/openshell/sandbox.sh clean $name"
  else
    warn "openshell が終了コード $rc で終わりました。openshell sandbox list で状態を確認し、不要なら clean $name で片付けてください"
  fi
  return "$rc"
}

# ---------------------------------------------------------------------------
# pull
# ---------------------------------------------------------------------------
# 取り出した内容のうち、持ち込んだ範囲（PULL_SCOPE）の外にある項目を、PULL_EXTRA に集める。
# $1 は pull 先の中のディレクトリ、$2 はそこまでの相対パス（最上位なら空）。
# 範囲の項目の親ディレクトリ（例: docs/content/claude を持ち込んだときの docs）は、中をたどって、範囲外のものだけを拾う。
# 名前に含まれる改行は ? にして、偽の行を差し込まれないようにする
scan_extras() {
  local dir="$1" rel="$2" entry base path s covered ancestor
  while IFS= read -r -d '' entry; do
    base="${entry##*/}"
    path="${rel:+$rel/}$base"
    covered=0
    ancestor=0
    for s in "${PULL_SCOPE[@]}"; do
      if [ "$path" = "$s" ] || [[ "$path" == "$s"/* ]]; then
        covered=1
        break
      fi
      if [[ "$s" == "$path"/* ]]; then
        ancestor=1
      fi
    done
    if [ "$covered" -eq 1 ]; then
      continue
    elif [ "$ancestor" -eq 1 ] && [ -d "$entry" ] && [ ! -L "$entry" ]; then
      scan_extras "$entry" "$path"
    else
      PULL_EXTRA+="  ${path//$'\n'/?}"$'\n'
    fi
  done < <(find "$dir" -mindepth 1 -maxdepth 1 -print0)
}

# 引数が無いときは、状態ファイルが 1 つだけならそれを使う
resolve_name() {
  local given="${1:-}" files=()
  if [ -n "$given" ]; then
    valid_name "$given" || die "名前の形式が不正です: $given"
    printf '%s\n' "$given"
    return 0
  fi
  local f
  for f in "$STATE_DIR"/*.src; do
    [ -e "$f" ] && files+=("$f")
  done
  case "${#files[@]}" in
    0) die "start で作ったサンドボックスの記録がありません。名前を指定してください" ;;
    1)
      f="${files[0]##*/}"
      valid_name "${f%.src}" || die "記録の名前の形式が不正です: ${f%.src}"
      printf '%s\n' "${f%.src}"
      ;;
    *) die "サンドボックスが複数あります。名前を指定してください: $(for f in "${files[@]}"; do f="${f##*/}"; printf '%s ' "${f%.src}"; done)" ;;
  esac
}

cmd_pull() {
  local name=""
  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help) usage; exit 0 ;;
      -*) die "不明な引数: $1" ;;
      *) [ -z "$name" ] || die "引数が多すぎます: $1"; name="$1"; shift ;;
    esac
  done
  need openshell "公式の install.sh で導入してください"
  need git "git を入れてください"
  need tar "tar を入れてください"
  name=$(resolve_name "$name")

  [ -f "$STATE_DIR/$name.src" ] || die "$name の記録がありません（start で作ったものだけ pull できます）"
  local src
  src=$(<"$STATE_DIR/$name.src")
  [ -d "$src" ] || die "元のディレクトリがありません: $src"

  local pulled="$STATE_DIR/pull-$name" orig="$STATE_DIR/orig-$name"
  rm -rf "$pulled" "$orig"
  mkdir -p "$pulled" "$orig"

  info "取り出します: $name:$SANDBOX_WORKDIR → $pulled"
  openshell sandbox download "$name" "$SANDBOX_WORKDIR" "$pulled" \
    || die "download に失敗しました。サンドボックスが Completed ならシェルを exit した後です（切断は Ctrl-P → Ctrl-Q）。openshell sandbox list で確認してください"

  # 比較の元は、持ち込んだ時点と同じ基準（.gitignore を尊重した追跡・未追跡ファイル）で作る
  # 範囲は、許可リストと、start の --include（記録は $name.inc）
  local scope=("${ALLOWLIST[@]}") items=() item line norm
  if [ -f "$STATE_DIR/$name.inc" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      if norm=$(normalize_include "$line"); then
        scope+=("$norm")
      else
        warn "--include の記録に不正な行があるので飛ばします"
      fi
    done <"$STATE_DIR/$name.inc"
  fi
  for item in "${scope[@]}"; do
    if [ -e "$src/$item" ] && ! path_has_symlink "$src" "$item"; then
      items+=("$item")
    fi
  done
  [ "${#items[@]}" -gt 0 ] || die "元のディレクトリに持ち込み対象のファイルがありません: $src"
  (
    cd -- "$src"
    git ls-files -z --cached --others --exclude-standard -- "${items[@]}" \
      | tar --null --ignore-failed-read -T - -cf -
  ) | tar -xf - -C "$orig"

  # サンドボックスが作った .git は削除する（start は .git を持ち込まない）。
  # .git/config の core.fsmonitor などで、取り出したディレクトリを git が処理するとコマンドが実行されうるため
  if [ -n "$(find "$pulled" -iname .git -print -quit)" ]; then
    warn "サンドボックス内に .git がありました。git の設定でコマンドが実行されうるので、取り出した内容から削除しました"
    find "$pulled" -iname .git -prune -exec rm -rf -- {} +
  fi

  local found=0
  for item in "${items[@]}"; do
    [ -e "$pulled/$item" ] && found=1
  done
  [ "$found" -eq 1 ] || die "取り出した内容に ${items[*]} が見当たりません。配置を確認してください: ls -la $pulled"

  info "元（持ち込み基準）: $orig"
  info "取り出した内容:     $pulled"

  # 以降の表示は、サンドボックス内で Claude が作った（信頼できない）内容を含む。sanitize で制御文字を落とす

  # 持ち込んでいない項目がサンドボックス内に作られていたら、diff には入れず警告する
  # （名前に含まれる改行は ? にして、偽の行を差し込まれないようにする）
  PULL_SCOPE=("${scope[@]}")
  PULL_EXTRA=""
  scan_extras "$pulled" ""
  if [ -n "$PULL_EXTRA" ]; then
    warn "持ち込んでいない項目がサンドボックス内にあります（diff の対象外。取り込まないでください）:"
    printf '%s' "$PULL_EXTRA" | sanitize >&2
  fi

  # サンドボックス内で本物の認証情報（sk-ant-…）を見つけたら警告する。ホストへ持ち帰る前に、人が中身を確認する
  # （-r はシンボリックリンクをたどらない。名前に含まれる改行は ? にする）
  local leaked
  leaked=$(grep -rIlZE 'sk-ant-[A-Za-z0-9_-]{10,}' "$pulled" 2>/dev/null | tr '\0\n' '\n?' || true)
  if [ -n "$leaked" ]; then
    warn "取り出した内容に sk-ant- で始まる文字列を含むファイルがあります（認証情報かもしれません。取り込まず、トークンの失効も検討してください）:"
    printf '%s\n' "$leaked" | sanitize >&2
  fi

  # シンボリックリンクは diff では比較できない。向き先を人が目で確認する
  local links
  links=$(find "$pulled" -type l -printf '  %P -> %l\0' | tr '\0\n' '\n?')
  if [ -n "$links" ]; then
    warn "サンドボックス内にシンボリックリンクがあります（diff では比較されません。向き先を確認し、取り込まないでください）:"
    printf '%s\n' "$links" | sanitize >&2
  fi

  # 持ち込んだ範囲（許可リストと --include）の項目だけを比較する。リンクをたどって、ホストの任意のファイルを読まないよう --no-dereference
  info "--------------------------------------------------------------------"
  local rc=0 item_rc out
  for item in "${scope[@]}"; do
    [ -e "$orig/$item" ] || [ -e "$pulled/$item" ] || [ -L "$pulled/$item" ] || continue
    # パスの途中（自分と親）にシンボリックリンクがあると、diff はそれをたどって、ホストのファイルの中身を表示してしまう
    # （--no-dereference が効くのは、最後の要素と、中をたどっている間の要素だけ）。--include でパスが深くなったので、先に検査する
    if path_has_symlink "$pulled" "$item"; then
      warn "パスの途中にシンボリックリンクがあるので、diff しません（向き先を確認し、取り込まないでください）: $item"
      [ "$rc" -ge 2 ] || rc=2
      continue
    fi
    item_rc=0
    # diff のエラーメッセージは名前が引用されないので表示しない（失敗は終了コードで警告する）
    out=$(cd -- "$STATE_DIR" && diff -ruN --no-dereference "orig-$name/$item" "pull-$name/$item" 2>/dev/null) || item_rc=$?
    # 見つかった認証情報らしき文字列は、画面（スクロールバックやログ）に残さないよう伏せる
    [ -z "$out" ] || printf '%s\n' "$out" | sanitize | sed 's/sk-ant-[A-Za-z0-9_-]\{10,\}/sk-ant-<伏せました>/g'
    [ "$item_rc" -le "$rc" ] || rc="$item_rc"
  done
  info "--------------------------------------------------------------------"

  # ホストで Claude Code や flutter を動かしたときに実行・解釈される設定は、変更の有無を強調する
  # 固定の 4 項目に加えて、--include で足した範囲もすべて対象にする（.githooks や scripts などを足したとき、見落としにくくするため）
  local changed="" risky_items=(.claude CLAUDE.md AGENTS.md pubspec.yaml) k
  for ((k = ${#ALLOWLIST[@]}; k < ${#scope[@]}; k++)); do
    risky_items+=("${scope[k]}")
  done
  for item in "${risky_items[@]}"; do
    [ -e "$orig/$item" ] || [ -e "$pulled/$item" ] || [ -L "$pulled/$item" ] || continue
    # 項目名は固定値なので、表示してよい（ファイル名はサンドボックス由来なので出さない）
    if ! (cd -- "$STATE_DIR" && diff -rqN --no-dereference "orig-$name/$item" "pull-$name/$item" >/dev/null 2>&1); then
      changed+="  $item"$'\n'
    fi
  done
  if [ -n "$changed" ]; then
    warn "ホストで実行・解釈される可能性のある項目が変わっています（.claude/settings*.json や hooks/ は Claude Code の起動で、--include で足した範囲も、コミット・ビルド・devcontainer などで実行されうる。上の diff を必ず読んでください）:"
    printf '%s' "$changed" >&2
  fi

  case "$rc" in
    0) info "差分はありません" ;;
    1 | 2)
      [ "$rc" -eq 1 ] || warn "diff の一部が比較できませんでした（上のシンボリックリンクなど）。表示されたぶんだけが比較結果です"
      info "差分があります。取り込みは人が行ってください。内容を読んでから、必要なファイルだけ $pulled から $src へコピーします（全体にパッチを当てない）"
      info "  コピーは cp -P（シンボリックリンクをたどらない）で。diff は実行権限などのモード変更を示さないので、コピー後に git diff --summary も見る"
      info "  $pulled は cd したり IDE で開いたりしない（サンドボックス由来の内容なので）"
      info "注意: 比較の元は pull 時点のホストの状態です。start の後にホストで編集した差も出ます"
      ;;
    *) die "diff が失敗しました（終了コード $rc）" ;;
  esac
}

# ---------------------------------------------------------------------------
# status / clean
# ---------------------------------------------------------------------------
cmd_status() {
  need openshell "公式の install.sh で導入してください"
  info "== ゲートウェイ =="
  openshell status || true
  info ""
  info "== サンドボックス =="
  openshell sandbox list || true
  info ""
  info "== プロバイダ =="
  openshell provider list || true
  info ""
  info "== イメージ（$IMAGE） =="
  if command -v docker >/dev/null 2>&1 && docker image inspect "$IMAGE" >/dev/null 2>&1; then
    local age version
    age=$(image_age_days)
    # イメージの中の claude の版（通信と権限を落として動かす。build の検証と同じ）
    version=$(docker run --rm --network none --cap-drop ALL --security-opt no-new-privileges \
      --entrypoint claude "$IMAGE" --version 2>/dev/null | head -n 1 | sanitize || true)
    info "Claude Code: ${version:-（取得できませんでした）}"
    info "作成: $(docker image inspect --format '{{.Created}}' "$IMAGE")${age:+（${age} 日前）}"
    warn_if_image_old
  else
    info "なし（build を実行してください）"
  fi
  info ""
  info "== start の記録（$STATE_DIR） =="
  local f found=0
  for f in "$STATE_DIR"/*.src; do
    [ -e "$f" ] || continue
    found=1
    f="${f##*/}"
    info "${f%.src}  ←  $(<"$STATE_DIR/$f")"
  done
  [ "$found" -eq 1 ] || info "なし"
}

clean_one() {
  local name="$1"
  valid_name "$name" || die "名前の形式が不正です: $name"
  if openshell sandbox get "$name" >/dev/null 2>&1; then
    if ! openshell sandbox delete "$name"; then
      warn "サンドボックス $name を削除できませんでした。記録は残します（もう一度 clean してください）"
      return 1
    fi
  else
    info "サンドボックス $name は既にありません"
  fi
  rm -f "$STATE_DIR/$name.src" "$STATE_DIR/$name.inc"
  rm -rf "$STATE_DIR/pull-$name" "$STATE_DIR/orig-$name"
  info "✅ $name を片付けました"
}

cmd_clean() {
  local name=""
  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help) usage; exit 0 ;;
      -*) die "不明な引数: $1" ;;
      *) [ -z "$name" ] || die "引数が多すぎます: $1"; name="$1"; shift ;;
    esac
  done
  need openshell "公式の install.sh で導入してください"

  local failed=0
  if [ -n "$name" ]; then
    clean_one "$name" || failed=1
  else
    local f found=0
    for f in "$STATE_DIR"/*.src; do
      [ -e "$f" ] || continue
      found=1
      f="${f##*/}"
      if ! valid_name "${f%.src}"; then
        warn "名前の形式が不正な記録を飛ばします: ${f%.src}"
        failed=1
        continue
      fi
      clean_one "${f%.src}" || failed=1
    done
    [ "$found" -eq 1 ] || info "start の記録がありません。名前を指定するか、openshell sandbox list を確認してください"
  fi
  rmdir "$STATE_DIR" 2>/dev/null || true
  info "プロバイダ・プロファイル・イメージは残してあります（消すなら openshell provider delete / provider profile delete / docker rmi）"
  return "$failed"
}

main() {
  local sub="${1:-}"
  [ $# -eq 0 ] || shift
  case "$sub" in
    build) cmd_build "$@" ;;
    setup) cmd_setup "$@" ;;
    start) cmd_start "$@" ;;
    pull) cmd_pull "$@" ;;
    status) cmd_status "$@" ;;
    clean) cmd_clean "$@" ;;
    "" | -h | --help | help) usage ;;
    *) usage >&2; die "不明なサブコマンド: $sub" ;;
  esac
}

main "$@"
