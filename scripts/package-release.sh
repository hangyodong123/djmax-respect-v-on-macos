#!/usr/bin/env bash
set -euo pipefail

# Packages GitHub Release artifacts:
#   1. dist/DJMAX-Launcher-<version>.dmg (+ .sha256) — always ad-hoc signed for public release
#   2. dist/djmax-mac-engine-<version>.tar.xz (+ .sha256) — sanitized & relocatable (skipped with --dmg-only)
# For an engine update, run --engine-only first, pin the resulting SHA-256 in
# PrebuiltEngineRelease, then run --dmg-only without regenerating the archive.
VERSION="${1:-v0.2.11}"
DMG_ONLY="${DJMAX_SKIP_ENGINE_ARCHIVE:-0}"
ENGINE_ONLY=0
for arg in "${@:2}"; do
  case "$arg" in
    --dmg-only) DMG_ONLY=1 ;;
    --engine-only) ENGINE_ONLY=1 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done
# Launcher-only releases use the pinned v0.2.7 engine.
if { [ "$VERSION" = "v0.2.8" ] || [ "$VERSION" = "v0.2.9" ] || [ "$VERSION" = "v0.2.10" ]; } && [ "$ENGINE_ONLY" != 1 ]; then
  DMG_ONLY=1
fi
if [ "$ENGINE_ONLY" = 1 ] && [ "$DMG_ONLY" = 1 ]; then
  echo "Choose either --engine-only or --dmg-only." >&2
  exit 2
fi
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
ENGINE_SRC="${DJMAX_ENGINE_SRC:-$HOME/Library/Application Support/DJMAXMac/Engines/wine-djmax-patched}"
STAGING_ROOT="$(mktemp -d /tmp/djmax-release-XXXXXX)"
trap 'rm -rf "$STAGING_ROOT"' EXIT
mkdir -p "$DIST_DIR"

ENGINE_OUT="$DIST_DIR/djmax-mac-engine-${VERSION}.tar.xz"
if [ "$ENGINE_ONLY" != 1 ] && [ -f "$ENGINE_OUT" ]; then
  # Preserve the exact archive pinned by the launcher when packaging a DMG again.
  ENGINE_MANAGER="$ROOT_DIR/Sources/DJMAXCore/EngineManager.swift"
  if grep -Fq "static let defaultTag = \"$VERSION\"" "$ENGINE_MANAGER"; then
    SHA="$(shasum -a 256 "$ENGINE_OUT" | awk '{print $1}')"
    if ! grep -Fq "static let defaultPinnedSHA256 = \"$SHA\"" "$ENGINE_MANAGER"; then
      echo "ERROR: Local engine archive does not match the SHA-256 pinned in EngineManager.swift" >&2
      exit 1
    fi
    (cd "$DIST_DIR" && shasum -a 256 -c "$(basename "$ENGINE_OUT").sha256")
    DMG_ONLY=1
  fi
fi

if [ "$ENGINE_ONLY" != 1 ]; then
  echo "==> [1/4] Building Release app bundle via scripts/package-app.sh (ad-hoc signed for public release)..."
  DJMAX_CODESIGN_ADHOC=1 DJMAX_SKIP_APPLICATIONS_SYNC=1 "$ROOT_DIR/scripts/package-app.sh"

  echo "==> [2/4] Creating drag-and-drop DMG (DJMAX-Launcher-${VERSION}.dmg)..."
  DMG_STAGE="$STAGING_ROOT/dmg"
  mkdir -p "$DMG_STAGE"
  cp -R "$DIST_DIR/DJMAX Launcher.app" "$DMG_STAGE/DJMAX Launcher.app"
  ln -s /Applications "$DMG_STAGE/Applications"
  xattr -cr "$DMG_STAGE/DJMAX Launcher.app" 2>/dev/null || true

  CODESIGN_INFO="$(codesign -dvv "$DMG_STAGE/DJMAX Launcher.app" 2>&1 || true)"
  if ! printf '%s\n' "$CODESIGN_INFO" | grep -Fq "Signature=adhoc"; then
    echo "ERROR: Public DMG app bundle must be ad-hoc signed (Signature=adhoc)." >&2
    exit 1
  fi

  codesign --verify --deep --strict "$DMG_STAGE/DJMAX Launcher.app"
  python3 - "$DMG_STAGE/DJMAX Launcher.app" <<'CHECK_PATHS'
from pathlib import Path
import os, sys
home = os.fsencode(Path.home())
for file in Path(sys.argv[1]).rglob("*"):
    if file.is_file() and home in file.read_bytes():
        sys.exit(f"ERROR: Build home directory found in {file.name}")
CHECK_PATHS
  APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DMG_STAGE/DJMAX Launcher.app/Contents/Info.plist")"
  if [ "$VERSION" != "v$APP_VERSION" ]; then
    echo "ERROR: Release tag $VERSION does not match app version $APP_VERSION" >&2
    exit 1
  fi

  DMG_OUT="$DIST_DIR/DJMAX-Launcher-${VERSION}.dmg"
  rm -f "$DMG_OUT" "$DMG_OUT.sha256"
  hdiutil create \
    -volname "DJMAX Mac Launcher" \
    -srcfolder "$DMG_STAGE" \
    -ov -format UDZO -imagekey zlib-level=9 \
    "$DMG_OUT" >/dev/null
  (cd "$DIST_DIR" && shasum -a 256 "$(basename "$DMG_OUT")" > "$(basename "$DMG_OUT").sha256")
  echo "    Created: $DMG_OUT ($(du -h "$DMG_OUT" | awk '{print $1}'))"
fi

if [ "$DMG_ONLY" = "1" ]; then
  echo "==> [3/4] Skipping engine archive (--dmg-only)."
  echo "==> [4/4] Release DMG artifacts ready in $DIST_DIR:"
  ls -lh "$DMG_OUT" "$DMG_OUT.sha256"
  exit 0
fi

echo "==> [3/4] Sanitizing & archiving prebuilt engine (djmax-mac-engine-${VERSION}.tar.xz)..."
if [ ! -x "$ENGINE_SRC/bin/wine" ]; then
  echo "ERROR: Patched engine not found at $ENGINE_SRC" >&2
  exit 1
fi

ENGINE_STAGE="$STAGING_ROOT/engine/wine-djmax-patched"
mkdir -p "$STAGING_ROOT/engine"
cp -a "$ENGINE_SRC" "$ENGINE_STAGE"

# Strip any machine-specific LC_ID_DYLIB paths (e.g. /Users/<name>/...) so archive is 100% relocatable & PII-free
python3 - "$ENGINE_STAGE" <<'PY'
import glob, os, subprocess, sys
root = sys.argv[1]
targets = (
    glob.glob(os.path.join(root, "lib", "wine", "x86_64-unix", "*.so"))
    + glob.glob(os.path.join(root, "lib", "*.dylib"))
)
fixed = 0
for p in targets:
    if os.path.islink(p) or not os.path.isfile(p):
        continue
    out = subprocess.run(["otool", "-D", p], capture_output=True, text=True).stdout.splitlines()
    ids = [ln.strip() for ln in out if ln.strip() and not ln.strip().endswith(":")]
    if any(i.startswith("/Users/") or i.startswith("/opt/homebrew/") or i.startswith("/tmp/") for i in ids):
        new_id = f"@rpath/{os.path.basename(p)}"
        os.chmod(p, os.stat(p).st_mode | 0o200)
        subprocess.run(["install_name_tool", "-id", new_id, p], check=True)
        subprocess.run(["codesign", "--force", "--sign", "-", p], stderr=subprocess.DEVNULL)
        fixed += 1

# Verify zero /Users/ or /opt/homebrew/ absolute Mach-O references remain
bad = []
all_bins = (
    glob.glob(os.path.join(root, "bin", "*"))
    + glob.glob(os.path.join(root, "lib", "wine", "x86_64-unix", "*.so"))
    + glob.glob(os.path.join(root, "lib", "*.dylib"))
)
for p in all_bins:
    if os.path.islink(p) or not os.path.isfile(p):
        continue
    out = subprocess.run(["otool", "-L", p], capture_output=True, text=True).stdout
    if "is not an object file" in out or not out:
        continue
    for line in out.splitlines():
        s = line.strip()
        if not s or s.endswith(":"):
            continue
        dep = s.split(" ")[0]
        if dep.startswith("/Users/") or dep.startswith("/opt/homebrew/") or dep.startswith("/tmp/"):
            bad.append((os.path.relpath(p, root), dep))
print(f"    Sanitized {fixed} Mach-O install_names; remaining absolute refs: {len(bad)}")
if bad:
    for item in bad[:20]:
        print("    BAD:", item)
    sys.exit(1)
PY

xattr -cr "$ENGINE_STAGE" 2>/dev/null || true

# Sign the new Wine server on the distribution copy only.
if ! codesign --verify --strict "$ENGINE_STAGE/bin/wineserver" >/dev/null 2>&1; then
  codesign --force --sign - "$ENGINE_STAGE/bin/wineserver"
fi
codesign --verify --strict "$ENGINE_STAGE/bin/wineserver"

# Bundle license notices inside the distributed engine archive for LGPL-2.1 / MIT compliance
mkdir -p "$ENGINE_STAGE/LICENSES"
cp -f "$ROOT_DIR/LICENSE" "$ENGINE_STAGE/LICENSES/LICENSE-MIT.txt"
cp -f "$ROOT_DIR/LICENSE-LGPL-2.1" "$ENGINE_STAGE/LICENSES/LICENSE-LGPL-2.1.txt"
cp -f "$ROOT_DIR/driver/maccoreasio/COPYING.LIB" "$ENGINE_STAGE/LICENSES/COPYING.LIB"
cat > "$ENGINE_STAGE/LICENSES/THIRD-PARTY-LICENSES.txt" <<'TXT'
DJMAX Mac Launcher Custom Engine — Open-Source License Notices

1. Wine / CrossOver 26.3.0 Open-Source Base + DJMAX Custom Patches
   License: LGPL-2.1-or-later (see COPYING.LIB)
   Upstream source: https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz
   Patches: https://github.com/hangyodong123/djmax-respect-v-on-macos/tree/main/scripts/patches

2. MacCoreASIO (maccoreasio.dll + maccoreasio.so)
   License: LGPL-2.1-or-later (see COPYING.LIB)
   Source: https://github.com/hangyodong123/djmax-respect-v-on-macos/tree/main/driver/maccoreasio

3. DXMT (v0.81 — d3d11.dll, dxgi.dll, winemetal.dll, winemetal.so)
   License: MIT
   Upstream: https://github.com/3Shain/dxmt

4. GStreamer.framework (bundled via Gcenx macOS Wine Staging 11.23)
   License: LGPL-2.1-or-later
   Upstream: https://github.com/Gcenx/macOS_Wine_builds
TXT

# Smoke-test the sanitized copy before compressing
"$ENGINE_STAGE/bin/wine" --version >/dev/null

rm -f "$ENGINE_OUT" "$ENGINE_OUT.sha256"
if command -v xz >/dev/null 2>&1; then
  COPYFILE_DISABLE=1 tar -cf - -C "$STAGING_ROOT/engine" wine-djmax-patched | xz -6 -T0 > "$ENGINE_OUT"
else
  COPYFILE_DISABLE=1 tar -cJf "$ENGINE_OUT" -C "$STAGING_ROOT/engine" wine-djmax-patched
fi
(cd "$DIST_DIR" && shasum -a 256 "$(basename "$ENGINE_OUT")" > "$(basename "$ENGINE_OUT").sha256")
echo "    Created: $ENGINE_OUT ($(du -h "$ENGINE_OUT" | awk '{print $1}'))"

echo "==> [4/4] Release artifacts ready in $DIST_DIR:"
ls -lh "$ENGINE_OUT" "$ENGINE_OUT.sha256"
if [ "$ENGINE_ONLY" != 1 ]; then
  ls -lh "$DMG_OUT" "$DMG_OUT.sha256"
fi
