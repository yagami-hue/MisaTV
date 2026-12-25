#!/usr/bin/env bash
set -euo pipefail

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
CACHE_DIR="${CACHE_DIR:-$ROOT/.rtcache/linux}"
RUNTIME_DIR="$ROOT/runtime"

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

[[ "$(uname -s)" == "Linux" ]] || fail "only Linux can prepare Linux runtimes"
[[ "$(uname -m)" == "x86_64" ]] || fail "only x86_64 is supported for now"

mkdir -p "$CACHE_DIR"
rm -rf "$RUNTIME_DIR"
mkdir -p "$RUNTIME_DIR"

fetch_verified() {
  local url="$1"
  local dest="$2"
  local sha="$3"
  if [[ -f "$dest" ]] && printf '%s  %s\n' "$sha" "$dest" | sha256sum -c - >/dev/null 2>&1; then
    echo "[=] cached $(basename "$dest")"
    return
  fi
  echo "[*] download $(basename "$dest")"
  curl -fL --retry 3 --retry-delay 2 --connect-timeout 30 -o "$dest.part" "$url"
  printf '%s  %s\n' "$sha" "$dest.part" | sha256sum -c -
  mv "$dest.part" "$dest"
}

assert_x86_64() {
  local file="$1"
  local header
  header="$(LC_ALL=C readelf -h "$file" 2>/dev/null || true)"
  echo "$header" | grep -q 'Class:.*ELF64' &&
      echo "$header" | grep -q 'Machine:.*X86-64' ||
      fail "not x86_64 ELF: $file"
}

JRE_VERSION="17.0.21.1"
JRE_ARCHIVE="$CACHE_DIR/OpenJDK17U-jre_x64_linux_hotspot_${JRE_VERSION}_2.tar.gz"
JRE_SHA="5a092a0bc21de4c3d855480edd7945be9cfe157b38cdb84dac280511893bb009"
fetch_verified \
  "https://github.com/adoptium/temurin17-binaries/releases/download/jdk-${JRE_VERSION}%2B2/OpenJDK17U-jre_x64_linux_hotspot_${JRE_VERSION}_2.tar.gz" \
  "$JRE_ARCHIVE" "$JRE_SHA"
JRE_STAGE="$CACHE_DIR/jre-stage"
rm -rf "$JRE_STAGE"
mkdir -p "$JRE_STAGE"
tar -xzf "$JRE_ARCHIVE" -C "$JRE_STAGE"
JRE_ROOT="$(find "$JRE_STAGE" -type f -path '*/bin/java' -print -quit)"
[[ -n "$JRE_ROOT" ]] || fail "JRE archive has no bin/java"
JRE_ROOT="$(dirname "$(dirname "$JRE_ROOT")")"
[[ -f "$JRE_ROOT/legal/java.base/LICENSE" ]] || fail "JRE legal/java.base/LICENSE missing"
cp -R "$JRE_ROOT" "$RUNTIME_DIR/jre"
assert_x86_64 "$RUNTIME_DIR/jre/bin/java"
"$RUNTIME_DIR/jre/bin/java" -version

DEX_ARCHIVE="$CACHE_DIR/dex-tools-v2.4.zip"
DEX_SHA="ee7c45eb3c1d2474a6145d8d447e651a736a22d9664b6d3d3be5a5a817dda23a"
fetch_verified \
  "https://gh-proxy.com/https://github.com/pxb1988/dex2jar/releases/download/v2.4/dex-tools-v2.4.zip" \
  "$DEX_ARCHIVE" "$DEX_SHA"
DEX_STAGE="$CACHE_DIR/dex-stage"
rm -rf "$DEX_STAGE"
mkdir -p "$DEX_STAGE"
unzip -q "$DEX_ARCHIVE" -d "$DEX_STAGE"
DEX_JAR="$(find "$DEX_STAGE" -type f -name 'dex-tools-v2.4.jar' -print -quit)"
[[ -n "$DEX_JAR" ]] || fail "dex2jar archive has no dex-tools-v2.4.jar"
mkdir -p "$RUNTIME_DIR/d2j"
find "$(dirname "$DEX_JAR")" -maxdepth 1 -type f -name '*.jar' -exec cp {} "$RUNTIME_DIR/d2j/" \;
[[ "$(find "$RUNTIME_DIR/d2j" -type f -name '*.jar' | wc -l | tr -d ' ')" -ge 10 ]] || fail "dex2jar jar count too small"

MAVEN_BASES=(
  "https://maven.aliyun.com/repository/public/"
  "https://mirrors.huaweicloud.com/repository/maven/"
  "https://repo1.maven.org/maven2/"
)

fetch_maven() {
  local rel="$1"
  local dest="$2"
  local cache="$CACHE_DIR/maven/$(basename "$rel")"
  local base
  mkdir -p "$(dirname "$cache")" "$(dirname "$dest")"
  if [[ -f "$cache.jar" && -f "$cache.sha1" ]] && \
     printf '%s  %s\n' "$(tr -d '[:space:]' < "$cache.sha1")" "$cache.jar" | sha1sum -c - >/dev/null 2>&1; then
    cp "$cache.jar" "$dest"
    return
  fi
  for base in "${MAVEN_BASES[@]}"; do
    if curl -fsSL --retry 2 --connect-timeout 30 -o "$cache.jar.part" "$base$rel" && \
       curl -fsSL --retry 2 --connect-timeout 30 -o "$cache.sha1.part" "$base$rel.sha1"; then
      mv "$cache.jar.part" "$cache.jar"
      mv "$cache.sha1.part" "$cache.sha1"
      printf '%s  %s\n' "$(tr -d '[:space:]' < "$cache.sha1")" "$cache.jar" | sha1sum -c -
      cp "$cache.jar" "$dest"
      return
    fi
    rm -f "$cache.jar.part" "$cache.sha1.part"
  done
  fail "Maven artifact download failed: $rel"
}

HOST_LIBS=(
  "com/squareup/okhttp3/okhttp/3.14.9/okhttp-3.14.9.jar"
  "com/squareup/okio/okio/1.17.5/okio-1.17.5.jar"
  "com/google/code/gson/gson/2.10.1/gson-2.10.1.jar"
  "org/jsoup/jsoup/1.17.2/jsoup-1.17.2.jar"
  "org/json/json/20180813/json-20180813.jar"
  "org/slf4j/slf4j-api/2.0.16/slf4j-api-2.0.16.jar"
  "org/slf4j/slf4j-simple/2.0.16/slf4j-simple-2.0.16.jar"
  "org/bouncycastle/bcprov-jdk18on/1.78.1/bcprov-jdk18on-1.78.1.jar"
  "org/xerial/sqlite-jdbc/3.46.1.0/sqlite-jdbc-3.46.1.0.jar"
)
mkdir -p "$RUNTIME_DIR/libs"
for rel in "${HOST_LIBS[@]}"; do
  fetch_maven "$rel" "$RUNTIME_DIR/libs/$(basename "$rel")"
done

PYTHON_VERSION="3.11.18"
PYTHON_ARCHIVE="$CACHE_DIR/cpython-${PYTHON_VERSION}-x86_64-unknown-linux-gnu.tar.gz"
PYTHON_SHA="d873f435e58d396a18858d4f52a335f1abe8cea385cb9d411ec511f958249d54"
fetch_verified \
  "https://github.com/astral-sh/python-build-standalone/releases/download/20261124/cpython-${PYTHON_VERSION}%2B20261124-x86_64-unknown-linux-gnu-install_only_stripped.tar.gz" \
  "$PYTHON_ARCHIVE" "$PYTHON_SHA"
PYTHON_STAGE="$CACHE_DIR/python-stage"
rm -rf "$PYTHON_STAGE"
mkdir -p "$PYTHON_STAGE"
tar -xzf "$PYTHON_ARCHIVE" -C "$PYTHON_STAGE"
cp -R "$PYTHON_STAGE/python" "$RUNTIME_DIR/python"
PYTHON_BIN="$RUNTIME_DIR/python/bin/python"
assert_x86_64 "$PYTHON_BIN"
PYTHON_SITE="$RUNTIME_DIR/python/lib/python3.11/site-packages"
"$PYTHON_BIN" -m pip install --disable-pip-version-check --no-input --no-compile \
  --only-binary=:all: --index-url https://pypi.org/simple/ \
  --target "$PYTHON_SITE" \
  requests urllib3 certifi charset-normalizer idna lxml beautifulsoup4 soupsieve \
  pycryptodome pyquery cssselect chardet requests-toolbelt typing-extensions \
  websocket-client 'pywasm==0.4.8'
printf 'bundled-by-kniephos\n' > "$PYTHON_SITE/.kniephos-libs-v2"
printf '0.4.8\n' > "$PYTHON_SITE/.kniephos-wheel-pywasm-0.4.8"
"$PYTHON_BIN" -B -c "import requests,urllib3,certifi,charset_normalizer,idna,lxml,bs4,soupsieve,Crypto,pyquery,cssselect,chardet,requests_toolbelt,typing_extensions,websocket,pywasm; print('Python runtime imports OK')"

NODE_VERSION="22.22.2"
NODE_ARCHIVE="$CACHE_DIR/node-v${NODE_VERSION}-linux-x64.tar.xz"
NODE_SHA="88fd1ce767091fd8d4a99fdb2356e98c819f93f3b1f8663853a2dee9b438068a"
fetch_verified "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz" "$NODE_ARCHIVE" "$NODE_SHA"
NODE_STAGE="$CACHE_DIR/node-stage"
rm -rf "$NODE_STAGE"
mkdir -p "$NODE_STAGE"
tar -xJf "$NODE_ARCHIVE" -C "$NODE_STAGE"
NODE_ROOT="$(find "$NODE_STAGE" -type f -path '*/bin/node' -print -quit)"
[[ -n "$NODE_ROOT" ]] || fail "Node archive has no bin/node"
mkdir -p "$RUNTIME_DIR/node/bin"
cp "$NODE_ROOT" "$RUNTIME_DIR/node/bin/node"
cp "$(dirname "$(dirname "$NODE_ROOT")")/LICENSE" "$RUNTIME_DIR/node/LICENSE"
assert_x86_64 "$RUNTIME_DIR/node/bin/node"
"$RUNTIME_DIR/node/bin/node" --version

UNIDBG_JARS=(
  "com/github/zhkl0228/unidbg-android/0.9.9/unidbg-android-0.9.9.jar"
  "com/github/zhkl0228/unidbg-api/0.9.9/unidbg-api-0.9.9.jar"
  "com/github/zhkl0228/unidbg-unicorn2/0.9.9/unidbg-unicorn2-0.9.9.jar"
  "com/github/zhkl0228/unidbg-dynarmic/0.9.9/unidbg-dynarmic-0.9.9.jar"
  "com/github/zhkl0228/unicorn/1.0.15/unicorn-1.0.15.jar"
  "com/github/zhkl0228/capstone/3.1.8/capstone-3.1.8.jar"
  "com/github/zhkl0228/keystone/0.9.7/keystone-0.9.7.jar"
  "com/github/zhkl0228/demumble/1.0.4/demumble-1.0.4.jar"
  "commons-codec/commons-codec/1.21.0/commons-codec-1.21.0.jar"
  "org/apache/commons/commons-collections4/4.5.0/commons-collections4-4.5.0.jar"
  "commons-io/commons-io/2.21.0/commons-io-2.21.0.jar"
  "com/alibaba/fastjson/1.2.83/fastjson-1.2.83.jar"
  "net/dongliu/apk-parser/2.6.10/apk-parser-2.6.10.jar"
  "net/java/dev/jna/jna/5.10.0/jna-5.10.0.jar"
  "org/scijava/native-lib-loader/2.3.5/native-lib-loader-2.3.5.jar"
  "org/slf4j/slf4j-api/2.0.16/slf4j-api-2.0.16.jar"
  "org/slf4j/slf4j-simple/2.0.16/slf4j-simple-2.0.16.jar"
  "org/ow2/asm/asm/9.7/asm-9.7.jar"
)
mkdir -p "$RUNTIME_DIR/unidbg"
for rel in "${UNIDBG_JARS[@]}"; do
  fetch_maven "$rel" "$RUNTIME_DIR/unidbg/$(basename "$rel")"
done
unzip -l "$RUNTIME_DIR/unidbg/unidbg-unicorn2-0.9.9.jar" | grep -q 'natives/linux_64/' || fail "unidbg unicorn2 lacks linux_64 natives"
unzip -l "$RUNTIME_DIR/unidbg/unidbg-dynarmic-0.9.9.jar" | grep -q 'natives/linux_64/' || fail "unidbg dynarmic lacks linux_64 natives"

ARIA2_SOURCE="$(command -v aria2c || true)"
ARIA2_KIND="not-bundled"
if [[ -n "$ARIA2_SOURCE" ]]; then
  ARIA2_DIR="$RUNTIME_DIR/aria2"
  mkdir -p "$ARIA2_DIR/bin" "$ARIA2_DIR/lib" "$ARIA2_DIR/licenses"
  cp "$ARIA2_SOURCE" "$ARIA2_DIR/bin/aria2c"
  chmod 755 "$ARIA2_DIR/bin/aria2c"
  assert_x86_64 "$ARIA2_DIR/bin/aria2c"
  if ldd "$ARIA2_DIR/bin/aria2c" | grep -q 'not found'; then
    fail "aria2c has unresolved shared libraries"
  fi
  "$ARIA2_DIR/bin/aria2c" --version >/dev/null
  ARIA2_KIND="system-x86_64"
else
  echo "[!] aria2c not found; BT/magnet support will fall back to system PATH"
fi

"$PYTHON_BIN" - "$RUNTIME_DIR" "$JRE_VERSION" "$PYTHON_VERSION" "$NODE_VERSION" "$ARIA2_KIND" <<'PY'
import json
import os
import sys

runtime, jre, python, node, aria2 = sys.argv[1:]
files = []
size = 0
for root, _, names in os.walk(runtime):
    for name in names:
        path = os.path.join(root, name)
        size += os.path.getsize(path)
        files.append(os.path.relpath(path, runtime))
manifest = {
    "platform": "linux-x64",
    "jre": jre,
    "python": python,
    "node": node,
    "aria2": aria2,
    "files": len(files),
    "bytes": size,
}
with open(os.path.join(runtime, "manifest.json"), "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY

echo "[+] Linux x64 runtime ready: $RUNTIME_DIR"
