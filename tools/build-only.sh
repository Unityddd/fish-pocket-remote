#!/usr/bin/env bash
# 触发 GitHub Actions 构建并等结果（不含推送），成功后把 ipa 取到 dist/。
set -euo pipefail
TOKEN="${1:?token}"
OWNER="${2:?owner}"
REPO="${3:?repo}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
API="https://api.github.com"
AUTH=(-H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")

echo "==> 触发"
curl -sS "${AUTH[@]}" -X POST "$API/repos/$OWNER/$REPO/actions/workflows/remote-ipa.yml/dispatches" \
  -d '{"ref":"main"}' -o /dev/null -w 'dispatch: %{http_code}\n'
sleep 12

run_id=""
for _ in $(seq 1 40); do
  run_id=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs?per_page=5" \
    | python3 -c 'import json,sys; d=json.load(sys.stdin); r=d.get("workflow_runs") or []; print(r[0]["id"] if r else "")' 2>/dev/null || true)
  [ -n "$run_id" ] && break
  sleep 6
done
[ -n "$run_id" ] || { echo "没有运行记录"; exit 1; }
echo "run: https://github.com/$OWNER/$REPO/actions/runs/$run_id"

state=""
for i in $(seq 1 320); do
  state=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$run_id" \
    | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("status"), d.get("conclusion") or "-")' 2>/dev/null || echo "unknown -")
  set -- $state
  printf '[%4d min] %s %s\n' "$((i/4))" "$1" "${2:-}"
  [ "$1" = "completed" ] && break
  sleep 15
done

set -- $state
if [ "${2:-}" != "success" ]; then
  echo "==> 失败，抓日志"
  curl -sS -L "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$run_id/logs" -o /tmp/run-logs.zip || true
  if [ -s /tmp/run-logs.zip ]; then
    rm -rf /tmp/run-logs && mkdir -p /tmp/run-logs
    python3 -c "import zipfile;zipfile.ZipFile('/tmp/run-logs.zip').extractall('/tmp/run-logs')" 2>/dev/null || true
    echo "--- error 行 ---"
    grep -rn "error:" /tmp/run-logs 2>/dev/null | head -25
  fi
  exit 1
fi

echo "==> 下载 ipa"
art=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$run_id/artifacts" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); a=[x for x in (d.get("artifacts") or []) if x["name"]=="FishPocketRemote-ipa"]; print(a[0]["archive_download_url"] if a else "")')
[ -n "$art" ] || { echo "没有 ipa artifact"; exit 1; }
mkdir -p "$ROOT/dist"
curl -sS -L "${AUTH[@]}" "$art" -o /tmp/ipa.zip
rm -rf "$ROOT/dist"/*; python3 -c "import zipfile;zipfile.ZipFile('/tmp/ipa.zip').extractall('$ROOT/dist')"
ls -lh "$ROOT/dist"
