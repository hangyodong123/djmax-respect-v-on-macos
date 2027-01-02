#!/usr/bin/env bash
set -euo pipefail

# Packages the compiled SwiftUI `DJMAXLauncher` binary into a native macOS `.app` bundle
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="DJMAX Launcher.app"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$APP_NAME"

echo "==> Building DJMAXLauncher & djmax-cli (Release)..."
swift build --disable-sandbox -c release --package-path "$ROOT_DIR"

BIN_DIR="$(swift build --disable-sandbox -c release --package-path "$ROOT_DIR" --show-bin-path)"

# Move a Wine window once without requiring macOS Accessibility permission.
if ! command -v x86_64-w64-mingw32-gcc >/dev/null; then
    echo "Missing window helper compiler. Run brew install mingw-w64." >&2
    exit 1
fi
x86_64-w64-mingw32-gcc -Os -s -mwindows -Wall -Wextra -Wl,--no-insert-timestamp \
    "$ROOT_DIR/driver/window-center/center.c" -o "$BIN_DIR/window-center.exe" -luser32

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_DIR/DJMAXLauncher" "$APP_DIR/Contents/MacOS/DJMAXLauncher"
cp "$BIN_DIR/djmax-cli" "$APP_DIR/Contents/Resources/djmax-cli"
cp "$BIN_DIR/window-center.exe" "$APP_DIR/Contents/Resources/window-center.exe"
cp "$ROOT_DIR/scripts/install-engine.sh" "$APP_DIR/Contents/Resources/install-engine.sh"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
chmod +x "$APP_DIR/Contents/MacOS/DJMAXLauncher" "$APP_DIR/Contents/Resources/djmax-cli" "$APP_DIR/Contents/Resources/install-engine.sh"

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ko</string>
    <key>CFBundleExecutable</key>
    <string>DJMAXLauncher</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>org.djmaxmac.launcher</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DJMAX Launcher</string>
    <key>CFBundleDisplayName</key>
    <string>DJMAX Mac Launcher</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.2.11</string>
    <key>CFBundleVersion</key>
    <string>22</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.games</string>
</dict>
</plist>
PLIST

# Remove the linker's debug map from public executables before signing.
# It contains the build machine's absolute Swift source and object paths.
if [ "${DJMAX_CODESIGN_ADHOC:-0}" = "1" ]; then
    /usr/bin/strip -S "$APP_DIR/Contents/MacOS/DJMAXLauncher" "$APP_DIR/Contents/Resources/djmax-cli"
fi

# Sign with persistent local Code Signing certificate if present (preserves macOS TCC permissions across rebuilds),
# or fall back to ad-hoc signing (`-`) for public releases and machines without a local cert.
SIGN_IDENTITY="${DJMAX_CODESIGN_IDENTITY:-DJMAX Mac Local Dev}"
CODESIGN_IDENTITIES="$(security find-identity -p codesigning 2>/dev/null || true)"
if [ "${DJMAX_CODESIGN_ADHOC:-0}" != "1" ] && grep -Fq "\"$SIGN_IDENTITY\"" <<<"$CODESIGN_IDENTITIES"; then
    echo "==> Signing with persistent local certificate: $SIGN_IDENTITY"
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
else
    # Ad-hoc codesign for clean local Apple Silicon execution
    codesign --force --deep --sign - "$APP_DIR"
fi
codesign --verify --deep --strict "$APP_DIR"

echo "==> Packaged native macOS app at: $APP_DIR"

if [ "${DJMAX_SKIP_APPLICATIONS_SYNC:-0}" != "1" ] && [ -d "/Applications/$APP_NAME" ] && [ -w "/Applications" ] && [ -w "/Applications/$APP_NAME" ]; then
    # A failed copy or signature check must leave the running installation intact.
    python3 - "$APP_DIR" "/Applications/$APP_NAME" <<'PY'
import ctypes, os, plistlib, subprocess, sys, tempfile
from pathlib import Path
source, target = map(Path, sys.argv[1:])
if target.is_symlink() or plistlib.loads((target / "Contents/Info.plist").read_bytes()).get("CFBundleIdentifier") != "org.djmaxmac.launcher":
    sys.exit("Unexpected application at installation path")
with tempfile.TemporaryDirectory(dir=target.parent, prefix=".djmax-install-") as folder:
    staged = Path(folder) / target.name
    subprocess.run(["/usr/bin/ditto", source, staged], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", staged], check=True)
    if ctypes.CDLL(None, use_errno=True).renamex_np(os.fsencode(staged), os.fsencode(target), 2):  # RENAME_SWAP
        raise OSError(ctypes.get_errno(), "Cannot swap application bundles")
PY
    echo "==> Synced existing install at: /Applications/$APP_NAME"
fi
