# OpenShell サンドボックス用イメージ（Claude Code 入り）。ビルドは sandbox.sh build から行う。
#
# OpenShell が求めるイメージの条件（examples/bring-your-own-container より）:
#   - 非 root の USER を宣言する
#   - /sandbox を作業ディレクトリにする
#   - iproute2 を入れる（ネットワーク名前空間の管理に使われる）
#   - distroless は使えない
# Node は `npm install -g` のときだけ必要（claude の実体は ELF の claude.exe）。
FROM node:24-bookworm-slim

# 既定は最新。固定する場合は sandbox.sh build --claude-version <版>（検証済みは 2.1.302）
ARG CLAUDE_CODE_VERSION=latest

# jq: .claude/hooks/ が依存する。無いと credential-guard.sh などが黙って素通りし、
#     exfil-guard.sh は異常終了する可能性がある
RUN apt-get update && apt-get install -y --no-install-recommends \
        curl ca-certificates git iproute2 jq \
    && rm -rf /var/lib/apt/lists/*

RUN npm install -g @anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}

# HOME は /sandbox。既定ポリシーでは /home が読み書きできず、HOME が /home/... だと ~/.claude を書けない可能性がある
RUN groupadd --gid 1500 app \
    && useradd --uid 1500 --gid app --home-dir /sandbox --create-home app

WORKDIR /sandbox
USER app
