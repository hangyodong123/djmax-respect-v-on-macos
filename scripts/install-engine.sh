#!/usr/bin/env bash
set -euo pipefail

# DJMAX-Mac Minimal Engine Installer (~230-250 MB total)
# Downloads isolated open-source Wine Staging (Gcenx) + DXMT (3Shain) into:
#   ~/Library/Application Support/DJMAXMac/Engines/
# Enforces a hard bandwidth cap before downloading to protect mobile tethering budgets.

ENGINES_DIR="${DJMAX_ENGINES_DIR:-$HOME/Library/Application Support/DJMAXMac/Engines}"
CACHE_DIR="$ENGINES_DIR/.downloads"
WINE_TARGET="$ENGINES_DIR/wine-baseline"
DXMT_TARGET="$ENGINES_DIR/dxmt-baseline"
MAX_BUDGET_MB="${DJMAX_MAX_DOWNLOAD_MB:-360}"
PINNED_WINE_TAG="${DJMAX_WINE_TAG:-11.23}"
PINNED_DXMT_TAG="${DJMAX_DXMT_TAG:-v0.81}"
PINNED_WINE_SHA256="${DJMAX_WINE_SHA256:-a0ed1eb91bdb90e255c62c4ad60521ac4b7b88bbb8759775c61d8921ef5eed63}"
PINNED_DXMT_SHA256="${DJMAX_DXMT_SHA256:-476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3}"
USE_LATEST="${DJMAX_USE_LATEST:-0}"

assert_safe_dir() {
  local dir="$1"
  if [ -z "$dir" ] || [ "$dir" = "/" ] || [ "$dir" = "$HOME" ] || [ "$dir" = "/tmp" ] || [ "$dir" = "/Users" ] || [ "$dir" = "/Applications" ]; then
    echo "ERROR: Refusing unsafe directory path: '$dir'" >&2
    exit 1
  fi
}

assert_safe_dir "$ENGINES_DIR"
assert_safe_dir "$WINE_TARGET"
assert_safe_dir "$DXMT_TARGET"

mkdir -p "$CACHE_DIR" "$WINE_TARGET" "$DXMT_TARGET"

echo "==> [1/4] Checking Rosetta 2 availability..."
if ! arch -x86_64 /usr/bin/true >/dev/null 2>&1; then
  echo "Installing Rosetta 2..."
  /usr/sbin/softwareupdate --install-rosetta --agree-to-license
fi
echo "    Rosetta 2: OK"

echo "==> [2/4] Querying verified open-source Wine Staging ($PINNED_WINE_TAG) & DXMT ($PINNED_DXMT_TAG) metadata..."
META_JSON="$CACHE_DIR/release-plan.json"

python3 - "$META_JSON" "$MAX_BUDGET_MB" "$PINNED_WINE_TAG" "$PINNED_DXMT_TAG" "$USE_LATEST" <<'PY'
import json
import sys
import urllib.request

out_path = sys.argv[1]
max_mb = float(sys.argv[2])
pinned_wine_tag = sys.argv[3]
pinned_dxmt_tag = sys.argv[4]
use_latest = sys.argv[5] == "1"

def fetch_json(url: str):
    req = urllib.request.Request(url, headers={"User-Agent": "DJMAX-Mac-Installer/0.1"})
    with urllib.request.urlopen(req, timeout=20) as resp:
        return json.loads(resp.read().decode("utf-8"))

def fetch_release(repo: str, pinned_tag: str):
    if not use_latest and pinned_tag:
        return fetch_json(f"https://api.github.com/repos/{repo}/releases/tags/{pinned_tag}")
    return fetch_json(f"https://api.github.com/repos/{repo}/releases/latest")

wine_rel = fetch_release("Gcenx/macOS_Wine_builds", pinned_wine_tag)
dxmt_rel = fetch_release("3Shain/dxmt", pinned_dxmt_tag)

wine_asset = None
for a in wine_rel.get("assets", []):
    name = a.get("name", "")
    if "wine-staging" in name and name.endswith(".tar.xz"):
        wine_asset = a
        break
if wine_asset is None:
    for a in wine_rel.get("assets", []):
        name = a.get("name", "")
        if "wine-devel" in name and name.endswith(".tar.xz"):
            wine_asset = a
            break

dxmt_asset = None
for a in dxmt_rel.get("assets", []):
    name = a.get("name", "")
    if name.endswith(".tar.gz") and "builtin" in name:
        dxmt_asset = a
        break
if dxmt_asset is None:
    for a in dxmt_rel.get("assets", []):
        name = a.get("name", "")
        if name.endswith(".tar.gz") and "dxmt" in name.lower():
            dxmt_asset = a
            break

if not wine_asset or not dxmt_asset:
    raise SystemExit("Could not locate expected Wine (.tar.xz) or DXMT (.tar.gz) release assets.")

wine_mb = wine_asset["size"] / (1024 * 1024)
dxmt_mb = dxmt_asset["size"] / (1024 * 1024)
total_mb = wine_mb + dxmt_mb

print(f"    Wine Release : {wine_rel.get('tag_name')} -> {wine_asset['name']} ({wine_mb:.1f} MB)")
print(f"    DXMT Release : {dxmt_rel.get('tag_name')} -> {dxmt_asset['name']} ({dxmt_mb:.1f} MB)")
print(f"    Total Size   : {total_mb:.1f} MB (Budget cap: {max_mb:.0f} MB)")

if total_mb > max_mb:
    raise SystemExit(f"ABORT: Total download ({total_mb:.1f} MB) exceeds tethering cap ({max_mb:.0f} MB).")

def extract_sha256(asset):
    digest = asset.get("digest") or ""
    if digest.startswith("sha256:"):
        return digest.split(":", 1)[1].strip().lower()
    return ""

plan = {
    "wine_tag": wine_rel.get("tag_name"),
    "wine_name": wine_asset["name"],
    "wine_url": wine_asset["browser_download_url"],
    "wine_size": wine_asset["size"],
    "wine_sha256": extract_sha256(wine_asset),
    "dxmt_tag": dxmt_rel.get("tag_name"),
    "dxmt_name": dxmt_asset["name"],
    "dxmt_url": dxmt_asset["browser_download_url"],
    "dxmt_size": dxmt_asset["size"],
    "dxmt_sha256": extract_sha256(dxmt_asset),
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(plan, f, indent=2)
PY

WINE_NAME=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["wine_name"])' "$META_JSON")
WINE_URL=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["wine_url"])' "$META_JSON")
WINE_TAG=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["wine_tag"])' "$META_JSON")
WINE_API_SHA=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("wine_sha256",""))' "$META_JSON")
DXMT_NAME=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["dxmt_name"])' "$META_JSON")
DXMT_URL=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["dxmt_url"])' "$META_JSON")
DXMT_TAG=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["dxmt_tag"])' "$META_JSON")
DXMT_API_SHA=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("dxmt_sha256",""))' "$META_JSON")

EXPECTED_WINE_SHA=""
EXPECTED_DXMT_SHA=""
if [ "$USE_LATEST" != "1" ] && [ "$PINNED_WINE_TAG" = "11.23" ]; then
  EXPECTED_WINE_SHA="$PINNED_WINE_SHA256"
elif [ -n "$WINE_API_SHA" ]; then
  EXPECTED_WINE_SHA="$WINE_API_SHA"
fi
if [ "$USE_LATEST" != "1" ] && [ "$PINNED_DXMT_TAG" = "v0.81" ]; then
  EXPECTED_DXMT_SHA="$PINNED_DXMT_SHA256"
elif [ -n "$DXMT_API_SHA" ]; then
  EXPECTED_DXMT_SHA="$DXMT_API_SHA"
fi

verify_sha256() {
  local file="$1"
  local expected="$2"
  if [ -z "$expected" ]; then
    return 0
  fi
  local actual
  actual=$(shasum -a 256 "$file" | awk '{print tolower($1)}')
  if [ "$actual" != "$expected" ]; then
    echo "ERROR: SHA-256 mismatch for $(basename "$file") (expected $expected, got $actual)" >&2
    rm -f "$file"
    exit 1
  fi
  echo "    SHA-256 verified: $(basename "$file")"
}

echo "==> [3/4] Downloading archives (resumable)..."
if [ ! -s "$CACHE_DIR/$WINE_NAME" ]; then
  curl -L --fail --progress-bar -o "$CACHE_DIR/$WINE_NAME.part" "$WINE_URL"
  mv "$CACHE_DIR/$WINE_NAME.part" "$CACHE_DIR/$WINE_NAME"
else
  echo "    Cached Wine archive found: $WINE_NAME"
fi
verify_sha256 "$CACHE_DIR/$WINE_NAME" "$EXPECTED_WINE_SHA"

if [ ! -s "$CACHE_DIR/$DXMT_NAME" ]; then
  curl -L --fail --progress-bar -o "$CACHE_DIR/$DXMT_NAME.part" "$DXMT_URL"
  mv "$CACHE_DIR/$DXMT_NAME.part" "$CACHE_DIR/$DXMT_NAME"
else
  echo "    Cached DXMT archive found: $DXMT_NAME"
fi
verify_sha256 "$CACHE_DIR/$DXMT_NAME" "$EXPECTED_DXMT_SHA"

echo "==> [4/4] Extracting isolated engine & integrating DXMT Metal layer..."
rm -rf "$WINE_TARGET" "$DXMT_TARGET"
mkdir -p "$WINE_TARGET" "$DXMT_TARGET"

tar -xf "$CACHE_DIR/$WINE_NAME" -C "$WINE_TARGET"
tar -xzf "$CACHE_DIR/$DXMT_NAME" -C "$DXMT_TARGET"

# Locate Wine root directory inside extracted .app bundle
WINE_RES_ROOT=$(find "$WINE_TARGET" -maxdepth 4 -type d -path "*/Contents/Resources/wine" | head -n 1)
if [ -z "$WINE_RES_ROOT" ]; then
  echo "ERROR: Could not find Contents/Resources/wine inside $WINE_TARGET" >&2
  exit 1
fi

# Locate DXMT x86_64-unix / x86_64-windows directories
DXMT_UNIX_SO=$(find "$DXMT_TARGET" -name "winemetal.so" | head -n 1 || true)
if [ -n "$DXMT_UNIX_SO" ]; then
  DXMT_BASE_DIR=$(dirname "$(dirname "$DXMT_UNIX_SO")")
  echo "    Overlaying DXMT ($DXMT_TAG) into Wine engine ($WINE_RES_ROOT)..."
  if [ -d "$DXMT_BASE_DIR/x86_64-unix" ] && [ -d "$WINE_RES_ROOT/lib/wine/x86_64-unix" ]; then
    cp -fp "$DXMT_BASE_DIR/x86_64-unix/"* "$WINE_RES_ROOT/lib/wine/x86_64-unix/"
    chmod 755 "$WINE_RES_ROOT/lib/wine/x86_64-unix/winemetal.so" 2>/dev/null || true
  fi
  if [ -d "$DXMT_BASE_DIR/x86_64-windows" ] && [ -d "$WINE_RES_ROOT/lib/wine/x86_64-windows" ]; then
    cp -fp "$DXMT_BASE_DIR/x86_64-windows/"* "$WINE_RES_ROOT/lib/wine/x86_64-windows/"
  fi
  if [ -d "$DXMT_BASE_DIR/i386-windows" ] && [ -d "$WINE_RES_ROOT/lib/wine/i386-windows" ]; then
    cp -fp "$DXMT_BASE_DIR/i386-windows/"* "$WINE_RES_ROOT/lib/wine/i386-windows/"
  fi
fi

# Record installed manifest
cat > "$ENGINES_DIR/manifest.json" <<EOF
{
  "wine_tag": "$WINE_TAG",
  "wine_archive": "$WINE_NAME",
  "wine_resource_root": "$WINE_RES_ROOT",
  "dxmt_tag": "$DXMT_TAG",
  "dxmt_archive": "$DXMT_NAME",
  "installed_at": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
}
EOF

# Remove quarantine flags so macOS Gatekeeper does not block Wine execution
xattr -dr com.apple.quarantine "$WINE_TARGET" "$DXMT_TARGET" 2>/dev/null || true

WINE_BIN="$WINE_RES_ROOT/bin/wine"
if [ ! -x "$WINE_BIN" ] && [ -x "$WINE_RES_ROOT/bin/wine64" ]; then
  WINE_BIN="$WINE_RES_ROOT/bin/wine64"
fi

echo "==> Verifying installed Wine binary..."
"$WINE_BIN" --version
echo "==> Done! Isolated Baseline Wine + DXMT installed at: $ENGINES_DIR"
