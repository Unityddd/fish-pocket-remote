#!/usr/bin/env bash
# 干净地取一次某个 run 的 ipa：下载到独立文件、校验、解压到 dist/。
#   ./fetch-ipa.sh <TOKEN> <OWNER> <REPO> <RUN_ID>
set -euo pipefail
TOKEN="${1:?}"; OWNER="${2:?}"; REPO="${3:?}"; RUN="${4:?}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AUTH=(-H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json")
TMP="/tmp/ipa-$RUN.zip"

URL=$(curl -sS "${AUTH[@]}" "https://api.github.com/repos/$OWNER/$REPO/actions/runs/$RUN/artifacts" \
  | python3 -c 'import json,sys; a=json.load(sys.stdin).get("artifacts") or []; print(a[0]["archive_download_url"] if a else "")')
[ -n "$URL" ] || { echo "没有 artifact"; exit 1; }

echo "==> 下载"
rm -f "$TMP"
curl -sS -L --retry 8 --retry-delay 5 --retry-all-errors -o "$TMP" "${AUTH[@]}" "$URL"
echo "大小: $(stat -c%s "$TMP" | awk '{printf "%.1fMB", $1/1e6}')"

echo "==> 校验外层 zip"
python3 - "$TMP" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
bad = z.testzip()
if bad: raise SystemExit(f"CRC 失败: {bad}")
print("CRC ok, 条目:", len(z.namelist()))
PY

echo "==> 解压"
rm -rf "$ROOT/dist"; mkdir -p "$ROOT/dist"
python3 -c "import zipfile;zipfile.ZipFile('$TMP').extractall('$ROOT/dist')"
ls -lh "$ROOT/dist"

echo "==> 校验 ipa"
python3 - "$ROOT/dist/FishPocketRemote.ipa" <<'PY'
import sys, zipfile, struct, plistlib
p = sys.argv[1]
z = zipfile.ZipFile(p)
bad = z.testzip()
if bad: raise SystemExit(f"ipa CRC 失败: {bad}")
names = z.namelist()
d = z.read('Payload/DshIOS.app/DshIOS')
_, _, _, _, ncmds, _, _ = struct.unpack('<IIIIIII', d[:28])
off, cmds = 32, []
for _ in range(ncmds):
    c, s = struct.unpack('<II', d[off:off+8]); cmds.append(c); off += s
info = plistlib.loads(z.read('Payload/DshIOS.app/Info.plist'))
print("条目数:", len(names))
print("LC_CODE_SIGNATURE:", "有" if 0x1d in cmds else "没有")
print("CodeResources:", any(n.endswith('_CodeSignature/CodeResources') for n in names if 'DshIOS.app/_CodeSignature' in n))
print("BundleId:", info.get('CFBundleIdentifier'), "| 名称:", info.get('CFBundleDisplayName'))
PY
