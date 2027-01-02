#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Usage: bash Tests/Wine/registry-cache.sh /absolute/path/to/wine-djmax-patched
set -eu
test "$#" = 1
engine="$(cd "$1" && pwd -P)"
source_dir="$(cd "$(dirname "$0")" && pwd -P)"
test -x "$engine/bin/wine" && test -x "$engine/bin/wineserver" || exit 1
umask 077
work="$(mktemp -d /private/tmp/djmax-regtest.XXXXXXXX)"
cleanup_registry_test() {
    # A failed assertion can leave Wine flushing the throwaway prefix.
    cd "$source_dir" || return
    if [ -d "$work/prefix" ] && ! "$WINESERVER" -w; then
        echo "Could not confirm test server shutdown. Kept $work" >&2
        return
    fi
    rm -rf -- "$work"
}
export HOME="$work/home" WINEPREFIX="$work/prefix" WINESERVER="$engine/bin/wineserver"
trap cleanup_registry_test EXIT
export WINEDLLOVERRIDES='winemenubuilder.exe,mscoree,mshtml=d' WINEDEBUG=-all
export DYLD_FALLBACK_LIBRARY_PATH="$engine/lib:/usr/lib" DJMAX_TEMP_REGISTRY_TEST=1
unset WINEDLLPATH WINELOADER
mkdir "$HOME" "$WINEPREFIX"
cd "$work"
x86_64-w64-mingw32-gcc -Wall -Werror -O2 "$source_dir/registry-cache.c" -ladvapi32 -o test.exe
# Each phase must read the previous server's files, not its live in-memory tree.
for phase in seed edit verify; do
    echo "Registry round trip ($phase) in $work"
    "$engine/bin/wine" "$work/test.exe" "$phase"
    "$WINESERVER" -w
done
