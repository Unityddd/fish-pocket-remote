#!/usr/bin/env bash
# 把仓库推到 GitHub（走 SSH，HTTPS 在这台机器上太慢）、触发构建、把 ipa 取回来。
#
#   ./push-and-build.sh <TOKEN> <OWNER> <REPO>
#
# TOKEN：建议用 classic token，勾 repo + workflow 两个 scope。
#   - repo     ：建私有仓库、登记部署密钥、查询运行
#   - workflow ：推送 .github/workflows 下的文件和手动触发工作流
# token 只在这一条命令里用，不落盘、不进 .git/config。
set -euo pipefail

TOKEN="${1:?用法: push-and-build.sh <TOKEN> <OWNER> <REPO>}"
OWNER="${2:?缺 OWNER}"
REPO="${3:?缺 REPO}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
API="https://api.github.com"
AUTH=(-H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")
KEY="$HOME/.ssh/github_fishpocket.pub"

say() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

say "确认 token 和账号"
me=$(curl -sS "${AUTH[@]}" "$API/user" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("login") or "")')
[ -n "$me" ] || { echo "token 无效或没有权限"; exit 1; }
echo "登录为：$me"

say "确保仓库存在：$OWNER/$REPO"
created=0
code=$(curl -sS -o /dev/null -w '%{http_code}' "${AUTH[@]}" "$API/repos/$OWNER/$REPO")
case "$code" in
  404)
    echo "仓库不存在，创建私有仓库"
    curl -sS "${AUTH[@]}" -X POST "$API/user/repos" \
      -d "{\"name\":\"$REPO\",\"private\":true,\"auto_init\":false}" \
      | python3 -c 'import json,sys; d=json.load(sys.stdin); print("created:", d.get("full_name") or d.get("message"))'
    created=1 ;;
  200) echo "仓库已存在" ;;
  *) echo "查询仓库失败：HTTP $code"; exit 1 ;;
esac

say "登记部署密钥（写权限，供本机 SSH 推送）"
[ -f "$KEY" ] || { echo "缺少 $KEY，先跑 ssh-keygen"; exit 1; }
curl -sS "${AUTH[@]}" -X POST "$API/repos/$OWNER/$REPO/keys" \
  -d "$(python3 -c 'import json,sys; print(json.dumps({"title":"dsh-server push key","key":open(sys.argv[1]).read().strip(),"read_only":False}))' "$KEY")" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("key:", (d.get("result") or d).get("title") or d.get("message"))'

say "SSH 推送（约 64MB，比 HTTPS 快得多）"
cd "$ROOT"
git remote remove origin 2>/dev/null || true
git remote add origin "git@github.com:$OWNER/$REPO.git"
if [ "$created" = "1" ]; then
  git push -f -u origin main
else
  git push -u origin main
fi

say "触发构建"
curl -sS "${AUTH[@]}" -X POST "$API/repos/$OWNER/$REPO/actions/workflows/remote-ipa.yml/dispatches" \
  -d '{"ref":"main"}' -o /dev/null -w 'dispatched: %{http_code}\n'
sleep 10

say "等这次运行出现"
run_id=""
for _ in $(seq 1 30); do
  run_id=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs?per_page=5" \
    | python3 -c 'import json,sys; d=json.load(sys.stdin); r=d.get("workflow_runs") or []; print(r[0]["id"] if r else "")')
  [ -n "$run_id" ] && break
  sleep 5
done
[ -n "$run_id" ] || { echo "没找到运行记录（可能是当前仓库还没启用 Actions）"; exit 1; }
echo "run id: $run_id"
echo "页面：https://github.com/$OWNER/$REPO/actions/runs/$run_id"

say "等它跑完（首次 30–60 分钟；失败会早停）"
state=""
for i in $(seq 1 240); do
  state=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$run_id" \
    | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("status"), d.get("conclusion") or "-")')
  set -- $state
  printf '[%4ds] %s %s\n' "$((i*15))" "$1" "${2:-}"
  [ "$1" = "completed" ] && break
  sleep 15
done

set -- $state
if [ "${2:-}" != "success" ]; then
  say "失败，抓日志"
  curl -sS -L "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$run_id/logs" -o /tmp/run-logs.zip || true
  if [ -s /tmp/run-logs.zip ]; then
    rm -rf /tmp/run-logs && mkdir -p /tmp/run-logs
    python3 -c "import zipfile;zipfile.ZipFile('/tmp/run-logs.zip').extractall('/tmp/run-logs')" 2>/dev/null || true
    grep -rn "error:" /tmp/run-logs 2>/dev/null | head -20
  fi
  exit 1
fi

say "下载 ipa"
art=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$run_id/artifacts" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); a=[x for x in (d.get("artifacts") or []) if x["name"]=="FishPocketRemote-ipa"]; print(a[0]["archive_download_url"] if a else "")')
[ -n "$art" ] || { echo "没找到 ipa artifact"; exit 1; }
mkdir -p "$ROOT/dist"
curl -sS -L "${AUTH[@]}" "$art" -o /tmp/ipa.zip
python3 -c "import zipfile;zipfile.ZipFile('/tmp/ipa.zip').extractall('$ROOT/dist')"
ls -lh "$ROOT/dist"
echo
echo "ipa 在：$ROOT/dist/FishPocketRemote.ipa"
