#!/usr/bin/env bash
# WorkBuddy2API Panel for Magisk — 构建脚本（Linux / macOS / Git Bash / CI）
#
# 从 workbuddy2api-panel 的 GitHub Release 下载 wb2api（linux-arm64 / linux-amd64），
# 按 checksums.txt 校验 SHA-256，然后打包为可刷入的 Magisk 模块 zip。
#
# 用法：
#   bash build.sh
#   VERSION=1.16.2 ARCHES="arm64" bash build.sh
#   MIRROR="" bash build.sh                       # 直连 GitHub（不使用加速源）
#   UPDATE_JSON="https://raw.githubusercontent.com/<OWNER>/<REPO>/main/update.json" bash build.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

VERSION="${VERSION:-1.16.2}"
ARCHES="${ARCHES:-arm64 x86_64}"
MIRROR="${MIRROR-https://v4.gh-proxy.org/}"
OUT_DIR="${OUT_DIR:-dist}"
CACHE_DIR="${CACHE_DIR:-.cache}"
UPDATE_JSON="${UPDATE_JSON:-}"
REPO="yreidev/workbuddy2api-panel"

PYTHON=""
for p in python3 python; do
  if command -v "$p" >/dev/null 2>&1 && "$p" -c 'import sys; sys.exit(0 if sys.version_info[0] == 3 else 1)' >/dev/null 2>&1; then
    PYTHON="$p"
    break
  fi
done
[ -n "$PYTHON" ] || { echo "需要 python3（用于打包 zip）" >&2; exit 1; }

step() { printf '==> %s\n' "$*"; }

# ---------- 模块版本 ----------
MODULE_VERSION="$(sed -n 's/^version=v\([^ ]*\).*/\1/p' module.prop | head -n 1)"
[ -n "$MODULE_VERSION" ] || { echo "无法从 module.prop 解析 version=" >&2; exit 1; }
echo "模块版本：v$MODULE_VERSION    上游 wb2api 版本：v$VERSION"

# ---------- 架构映射 ----------
abi_of() {
  case "$1" in
    arm64)  echo "arm64-v8a" ;;
    x86_64) echo "x86_64" ;;
    *) return 1 ;;
  esac
}
goarch_of() {
  case "$1" in
    arm64)  echo "arm64" ;;
    x86_64) echo "amd64" ;;
    *) return 1 ;;
  esac
}
for a in $ARCHES; do
  abi_of "$a" >/dev/null || { echo "不支持的架构：$a（只支持 arm64、x86_64）" >&2; exit 1; }
done

mirror_url() {
  if [ -n "$MIRROR" ]; then
    printf '%s/%s\n' "${MIRROR%/}" "$1"
  else
    printf '%s\n' "$1"
  fi
}

download() { # url out
  local url="$1" out="$2"
  [ -f "$out" ] && return 0
  step "下载 $url"
  if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 --connect-timeout 20 -o "$out.part" "$url"
  elif command -v wget >/dev/null 2>&1; then
    wget -O "$out.part" "$url"
  else
    echo "需要 curl 或 wget" >&2; return 1
  fi
  mv -f "$out.part" "$out"
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print tolower($1)}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print tolower($1)}'
  else
    "$PYTHON" - "$1" <<'PY'
import hashlib, sys
h = hashlib.sha256()
with open(sys.argv[1], "rb") as f:
    for chunk in iter(lambda: f.read(1 << 20), b""):
        h.update(chunk)
print(h.hexdigest())
PY
  fi
}

mkdir -p "$CACHE_DIR"
REL_BASE="https://github.com/$REPO/releases/download/v$VERSION"
CHECKSUMS="$CACHE_DIR/checksums-v$VERSION.txt"
download "$(mirror_url "$REL_BASE/checksums.txt")" "$CHECKSUMS"

for a in $ARCHES; do
  goarch="$(goarch_of "$a")"
  asset="wb2api-panel-v$VERSION-linux-$goarch.tar.gz"
  archive="$CACHE_DIR/$asset"
  download "$(mirror_url "$REL_BASE/$asset")" "$archive"

  expected="$(awk -v f="$asset" '$2 == f || $2 == ("*" f) { print tolower($1); exit }' "$CHECKSUMS")"
  [ -n "$expected" ] || { echo "checksums.txt 里找不到 $asset 的 SHA-256，已中止" >&2; exit 1; }
  actual="$(sha256_of "$archive")"
  if [ "$actual" != "$expected" ]; then
    rm -f "$archive"
    echo "SHA-256 校验失败：$asset" >&2
    echo "  期望：$expected" >&2
    echo "  实际：$actual" >&2
    exit 1
  fi
  echo "  SHA-256 校验通过：$asset"
done

# ---------- 组装 staging ----------
STAGE="$ROOT/build/stage"
rm -rf "$STAGE"
mkdir -p "$STAGE/scripts" "$STAGE/docs"

step "复制模块文件到 staging"
cp -f module.prop customize.sh service.sh action.sh uninstall.sh README.md "$STAGE/"
cp -f scripts/wb2api.sh scripts/wb2api.conf "$STAGE/scripts/"
rm -rf "$STAGE/zoneinfo"
cp -r zoneinfo "$STAGE/zoneinfo"

for a in $ARCHES; do
  goarch="$(goarch_of "$a")"
  abi="$(abi_of "$a")"
  asset="wb2api-panel-v$VERSION-linux-$goarch.tar.gz"
  archive="$CACHE_DIR/$asset"
  extract="$ROOT/build/extract-$goarch"
  rm -rf "$extract"
  mkdir -p "$extract"
  step "解压 $asset"
  tar -xzf "$archive" -C "$extract"

  mkdir -p "$STAGE/bin/$abi"
  cp -f "$extract/wb2api" "$STAGE/bin/$abi/wb2api"
  # 上游许可证与声明（随二进制一起分发）
  for doc in LICENSE NOTICE config.example.json README.md; do
    if [ -f "$extract/$doc" ]; then
      if [ "$doc" = "README.md" ]; then
        cp -f "$extract/$doc" "$STAGE/docs/README.upstream.md"
      else
        cp -f "$extract/$doc" "$STAGE/docs/$doc"
      fi
    fi
  done
done

# ---------- 写入版本信息 ----------
step "写入模块版本信息"
MODULE_VERSION="$MODULE_VERSION" VERSION="$VERSION" UPDATE_JSON="$UPDATE_JSON" "$PYTHON" - "$STAGE/module.prop" <<'PY'
import os, sys
path = sys.argv[1]
mv = os.environ["MODULE_VERSION"]
uv = os.environ["VERSION"]
uj = os.environ["UPDATE_JSON"]
lines = open(path, encoding="utf-8").read().splitlines()
out, has_update = [], False
for line in lines:
    if line.startswith("version="):
        out.append(f"version=v{mv} (wb2api v{uv})")
    elif line.startswith("updateJson="):
        if uj:
            out.append(f"updateJson={uj}")
            has_update = True
    else:
        out.append(line)
if uj and not has_update:
    out.append(f"updateJson={uj}")
open(path, "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")
PY

# ---------- 打包 ----------
# Unix 上先补执行位再打包；Windows（Git Bash）下无文件权限位，installer 会自行 chmod
if [ "$(uname -o 2>/dev/null || true)" != "Msys" ]; then
  chmod 755 "$STAGE/customize.sh" "$STAGE/service.sh" "$STAGE/action.sh" "$STAGE/uninstall.sh" \
            "$STAGE/scripts/wb2api.sh" "$STAGE"/bin/*/wb2api 2>/dev/null || true
fi

mkdir -p "$OUT_DIR"
ZIP="$ROOT/$OUT_DIR/workbuddy2api-panel-magisk-v$MODULE_VERSION.zip"
rm -f "$ZIP"
step "打包 $(basename "$ZIP")"
"$PYTHON" - "$STAGE" "$ZIP" <<'PY'
import os, sys, zipfile
stage, out = sys.argv[1], sys.argv[2]
items = ["module.prop", "customize.sh", "service.sh", "action.sh", "uninstall.sh",
         "README.md", "scripts", "docs", "zoneinfo", "bin"]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for it in items:
        p = os.path.join(stage, it)
        if os.path.isfile(p):
            z.write(p, it)
        elif os.path.isdir(p):
            for root, dirs, files in os.walk(p):
                dirs.sort()
                files.sort()
                for f in files:
                    full = os.path.join(root, f)
                    arc = os.path.relpath(full, stage).replace(os.sep, "/")
                    z.write(full, arc)
PY

# 自检：关键条目必须在
"$PYTHON" - "$ZIP" <<'PY'
import sys, zipfile
need = ["module.prop", "customize.sh", "service.sh", "action.sh", "uninstall.sh",
        "scripts/wb2api.sh", "scripts/wb2api.conf", "zoneinfo/Asia/Shanghai"]
names = set(zipfile.ZipFile(sys.argv[1]).namelist())
missing = [n for n in need if n not in names]
if missing:
    raise SystemExit("zip 缺少条目: " + ", ".join(missing))
PY

echo
if command -v du >/dev/null 2>&1; then
  echo "构建完成：$ZIP （$(du -h "$ZIP" | awk '{print $1}')）"
else
  echo "构建完成：$ZIP"
fi
echo "架构：$ARCHES"
echo "刷入方式：Magisk / KernelSU / APatch 模块页 → 从本地安装 → 选择上面的 zip → 重启设备"
