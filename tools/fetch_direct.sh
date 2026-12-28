#!/bin/bash
# 取“手机直连”模块：源码在私有仓库，用只读的部署钥匙（仓库 Secrets 里的 DIRECT_DEPLOY_KEY）取到 .direct/，
# 取哪个版本钉在 direct.ref。没有钥匙（比如别人 fork 的仓库）就不取：App 照常编，只是没有直连功能。
# 这个仓库和它的云端日志是公开的：这里和后面的编译都不许把模块的文件名、源码、编译输出印出来。
set -euo pipefail
if [ -z "${DIRECT_KEY:-}" ]; then echo "没有放直连模块的钥匙，这次不带直连功能"; exit 0; fi
ref=$(tr -d ' \r\n' < direct.ref)
key=$(mktemp)
trap 'rm -f "$key"' EXIT
printf '%s\n' "$DIRECT_KEY" > "$key"
chmod 600 "$key"
export GIT_SSH_COMMAND="ssh -i $key -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"
rm -rf .direct
git init -q .direct
git -C .direct remote add origin git@github.com:lixueling-bot/miaow-direct.git
if ! git -C .direct fetch -q --depth 1 origin "$ref" > /dev/null 2>&1; then
  rm -rf .direct
  echo "::error::取不到直连模块：钥匙不对，或者 direct.ref 里的版本不存在"
  exit 1
fi
git -C .direct checkout -q FETCH_HEAD
rm -rf .direct/.git
echo "直连模块取到了（${ref:0:7}）"
