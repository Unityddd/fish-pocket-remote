#!/usr/bin/env bash
# 反复触发构建，直到真正跑起来：macOS runner 紧张时排队会被系统清掉，
# 那种失败（job 一步没跑、runner 为空）就重来，真正跑起来后的失败才算数。
#
#   ./build-retry.sh <TOKEN> <OWNER> <REPO> [次数]
set -uo pipefail
TOKEN="${1:?}"; OWNER="${2:?}"; REPO="${3:?}"; TRIES="${4:-8}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
API="https://api.github.com"
AUTH=(-H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")
json() { python3 -c "$1"; }

for attempt in $(seq 1 "$TRIES"); do
  echo "===== 第 $attempt 次尝试 ====="
  curl -sS "${AUTH[@]}" -X POST "$API/repos/$OWNER/$REPO/actions/workflows/remote-ipa.yml/dispatches" \
    -d '{"ref":"main"}' -o /dev/null -w 'dispatch: %{http_code}\n'
  sleep 12

  run=""
  for _ in $(seq 1 30); do
    run=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs?per_page=3" \
      | json 'import json,sys; r=json.load(sys.stdin).get("workflow_runs") or []; print(r[0]["id"] if r else "")')
    [ -n "$run" ] && break
    sleep 5
  done
  [ -n "$run" ] || { echo "没有拿到 run"; continue; }
  echo "run: $run  https://github.com/$OWNER/$REPO/actions/runs/$run"

  state=""
  for i in $(seq 1 320); do
    state=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$run" \
      | json 'import json,sys; d=json.load(sys.stdin); print(d.get("status"), d.get("conclusion") or "-")')
    set -- $state
    printf '[%3d min] %s %s\n' "$((i/4))" "$1" "${2:-}"
    [ "$1" = "completed" ] && break
    sleep 15
  done
  set -- $state

  if [ "${2:-}" = "success" ]; then
    echo "==> 成功，下载 ipa"
    art=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$run/artifacts" \
      | json 'import json,sys; d=json.load(sys.stdin); a=[x for x in (d.get("artifacts") or []) if x["name"]=="FishPocketRemote-ipa"]; print(a[0]["archive_download_url"] if a else "")')
    [ -n "$art" ] || { echo "没有 artifact"; exit 1; }
    mkdir -p "$ROOT/dist"
    curl -sS -L "${AUTH[@]}" "$art" -o /tmp/ipa.zip
    rm -rf "$ROOT/dist"/*; python3 -c "import zipfile;zipfile.ZipFile('/tmp/ipa.zip').extractall('$ROOT/dist')"
    ls -lh "$ROOT/dist"; exit 0
  fi

  # 判断是不是「排队被清掉」：job 没拿到 runner、没有步骤
  info=$(curl -sS "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$run/jobs" \
    | json 'import json,sys; d=json.load(sys.stdin); js=d.get("jobs") or []; print(len(js), len(js[0].get("steps") or []) if js else -1)')
  set -- $info
  echo "jobs=$1 steps=$2"

  if [ "$2" -le 0 ] 2>/dev/null; then
    echo "==> 排队被系统清掉（没分到 runner），重试"
    sleep 20
    continue
  fi

  echo "==> 真正跑起来后失败，抓日志"
  curl -sS -L "${AUTH[@]}" "$API/repos/$OWNER/$REPO/actions/runs/$run/logs" -o /tmp/run-logs.zip || true
  rm -rf /tmp/run-logs && mkdir -p /tmp/run-logs
  python3 -c "import zipfile;zipfile.ZipFile('/tmp/run-logs.zip').extractall('/tmp/run-logs')" 2>/dev/null || true
  echo "--- error 行 ---"; grep -rn "error:" /tmp/run-logs 2>/dev/null | head -25
  echo "--- 失败步骤 ---"
  python3 - "$run" <<'PY'
import json,subprocess,sys,os
PY
  exit 1
done
echo "==> 多次排队失败，稍后再试"; exit 1
