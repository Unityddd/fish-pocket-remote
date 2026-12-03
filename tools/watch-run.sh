#!/usr/bin/env bash
# 盯一个已经存在的运行，跑完把 ipa 取到 dist/，失败就把 error 行捞出来。
#   ./watch-run.sh <TOKEN> <OWNER> <REPO> <RUN_ID>
set -euo pipefail
TOKEN="${1:?}"; OWNER="${2:?}"; REPO="${3:?}"; RUN="${4:?}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
API="https://api.github.com"
AUTH=(-H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")

state=""
for i in $(seq 1 480); do
  state=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$RUN" \
    | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("status"), d.get("conclusion") or "-")' 2>/dev/null || echo "unknown -")
  set -- $state
  printf '[%3d min] %s %s\n' "$((i/4))" "$1" "${2:-}"
  [ "$1" = "completed" ] && break
  sleep 15
done

set -- $state
if [ "${2:-}" != "success" ]; then
  echo "==> 失败，抓日志"
  curl -sS -L "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$RUN/logs" -o /tmp/run-logs.zip || true
  if [ -s /tmp/run-logs.zip ]; then
    rm -rf /tmp/run-logs && mkdir -p /tmp/run-logs
    python3 -c "import zipfile;zipfile.ZipFile('/tmp/run-logs.zip').extractall('/tmp/run-logs')" 2>/dev/null || true
    echo "--- error 行 ---"; grep -rn "error:" /tmp/run-logs 2>/dev/null | head -30
    echo "--- 最后几行 ---"; find /tmp/run-logs -type f -name "*" | head -1 | xargs tail -20 2>/dev/null
  fi
  exit 1
fi

echo "==> 下载 ipa"
art=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$RUN/artifacts" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); a=[x for x in (d.get("artifacts") or []) if x["name"]=="FishPocketRemote-ipa"]; print(a[0]["archive_download_url"] if a else "")')
[ -n "$art" ] || { echo "没有 ipa artifact"; exit 1; }
mkdir -p "$ROOT/dist"
curl -sS -L "${AUTH[@]}" "$art" -o /tmp/ipa.zip
rm -rf "$ROOT/dist"/*; python3 -c "import zipfile;zipfile.ZipFile('/tmp/ipa.zip').extractall('$ROOT/dist')"
ls -lh "$ROOT/dist"
