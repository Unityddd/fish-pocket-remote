#!/usr/bin/env bash
# 盯一次构建；成功后从自动发布的 Release 用代理下载 ipa 并校验。
#   ./watch-release.sh <TOKEN> <OWNER> <REPO> <RUN_ID> [proxy]
set -euo pipefail
TOKEN="${1:?}"; OWNER="${2:?}"; REPO="${3:?}"; RUN="${4:?}"
PROXY="${5:-socks5h://127.0.0.1:10808}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AUTH=(-H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json")

for i in $(seq 1 400); do
  st=$(curl -sS "${AUTH[@]}" "https://api.github.com/repos/$OWNER/$REPO/actions/runs/$RUN" \
    | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("status"), d.get("conclusion") or "-")')
  set -- $st
  printf '[%3d min] %s %s\n' "$((i/4))" "$1" "${2:-}"
  [ "$1" = "completed" ] && break
  sleep 15
done
set -- $st
if [ "${2:-}" != "success" ]; then echo "构建失败：$1 $2"; exit 1; fi

echo "==> 找自动发布的 Release"
TAG=$(curl -sS "${AUTH[@]}" "https://api.github.com/repos/$OWNER/$REPO/releases?per_page=10" \
  | python3 -c 'import json,sys; rs=[r for r in json.load(sys.stdin) if r["tag_name"].startswith("build-")]; rs.sort(key=lambda r: r["created_at"]); print(rs[-1]["tag_name"] if rs else "")')
echo "tag: $TAG"
URL=$(curl -sS "${AUTH[@]}" "https://api.github.com/repos/$OWNER/$REPO/releases/tags/$TAG" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); a=d.get("assets") or []; print(a[0]["browser_download_url"] if a else "")')
[ -n "$URL" ] || { echo "Release 里没有资产（可能还在上传）"; exit 1; }
echo "url: $URL"

echo "==> 走代理下载"
mkdir -p "$ROOT/dist"; rm -f "$ROOT/dist"/*.ipa
curl -sS -L --retry 5 --retry-all-errors -x "$PROXY" -o "$ROOT/dist/FishPocketRemote.ipa" \
  -w "下载 %{size_download} bytes 速度 %{speed_download} B/s\n" "$URL"
ls -lh "$ROOT/dist"

echo "==> 校验"
python3 - "$ROOT/dist/FishPocketRemote.ipa" <<'PY'
import sys, zipfile, struct, plistlib
z = zipfile.ZipFile(sys.argv[1])
assert z.testzip() is None, "CRC 失败"
names = z.namelist()
d = z.read('Payload/DshIOS.app/DshIOS')
_,_,_,_,ncmds,_,_ = struct.unpack('<IIIIIII', d[:28])
off, cmds = 32, []
for _ in range(ncmds):
    c, s = struct.unpack('<II', d[off:off+8]); cmds.append(c); off += s
info = plistlib.loads(z.read('Payload/DshIOS.app/Info.plist'))
print("条目数:", len(names))
print("LC_CODE_SIGNATURE:", "有" if 0x1d in cmds else "没有")
print("CodeResources:", any(n.endswith('DshIOS.app/_CodeSignature/CodeResources') for n in names))
print("BundleId:", info.get('CFBundleIdentifier'), "| 名称:", info.get('CFBundleDisplayName'))
print("有 nodejs-project:", any('nodejs-project' in n for n in names))
PY
echo "完成"
