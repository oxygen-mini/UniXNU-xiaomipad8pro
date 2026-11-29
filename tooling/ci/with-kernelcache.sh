#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Run COMMAND with the 27.3 line's KC base present, then delete it, whatever COMMAND does. The IPSW members fetched are the two
# kernelcaches the line's builds read (by HTTP range requests from Apple's CDN: tooling/k273/ipsw-members.py):
#   - kernelcache.release.mac17j, the 27.3 collection the KC is built from (K273_KC, pin d1003b51...), and
#   - kernelcache.release.vma2, the 27.3 paravirtual collection (the vma2macosap identity, K273_KC_VMA2). It is not the KC's base:
#     it is the ABI reference NativeGopDisplay's IOMobileFramebuffer declarations come from. The 27.0.1 vma2 collection the k27 tree
#     keeps at out/kc/kc27.bin plays that part on a maintainer's machine, but no such file exists on a runner, and NativeGopDisplay
#     (tooling/k27/build-native-gop-display.sh) falls back to check-family-abi.py against it when the base has no AppleParavirtDisplay
#     to name the pure virtual slots — mac17j does not, so the fallback is the path CI takes. The 27.3 IPSW carries a vma2
#     collection of its own, and its IOMobileFramebuffer/IOMobileFramebufferLegacy/IOMFBSwapIORequest vtables and instance sizes are
#     mac17j's exactly (0 slots differing; 144 / 9120 / 4056), so it is a reference for the same line rather than another line's.
# Both are decompressed and the mac17j one checked against the profile's pin (tooling/k273/decompress-kernelcache.py), placed where
# the build reads them, and removed with their download on exit. CI must never cache or upload either (docs/ci.md): keep them out of
# every actions/cache and actions/upload-artifact path (this script puts them under $KC_DIR, default $RUNNER_TEMP or /tmp, never in
# the workspace).
#
#   tooling/ci/with-kernelcache.sh COMMAND [ARGS...]
#     COMMAND sees K273_KC=<the KC base>, K273_KC_VMA2=<the ABI reference> and K273_INPUTS=<its inputs folder>
set -euo pipefail
D=$(cd "$(dirname "$0")/../.." && pwd)
[ $# -gt 0 ] || { echo "usage: with-kernelcache.sh COMMAND [ARGS...]" >&2; exit 2; }
BASE=${KC_DIR:-${RUNNER_TEMP:-/tmp}}
W=$(mktemp -d "$BASE/piano-kc.XXXXXX")
cleanup() {
  rm -rf "$W"
  [ ! -e "$W" ] && echo "with-kernelcache: removed the kernelcaches and their download ($W)"
}
trap cleanup EXIT INT TERM
python3 "$D/tooling/k273/ipsw-members.py" fetch --out "$W/ipsw" KernelCache
# The vma2 collection lives under the vma2macosap identity, not k114cap's, so it is a second fetch by identity.
python3 "$D/tooling/k273/ipsw-members.py" fetch --out "$W/ipsw" --identity vma2macosap KernelCache
IM4P=$(find "$W/ipsw" -name 'kernelcache.release.mac17j' -type f | head -1)
[ -n "$IM4P" ] || { echo "with-kernelcache: no kernelcache.release.mac17j fetched" >&2; exit 1; }
VMA2=$(find "$W/ipsw" -name 'kernelcache.release.vma2' -type f | head -1)
[ -n "$VMA2" ] || { echo "with-kernelcache: no kernelcache.release.vma2 fetched (the ABI reference)" >&2; exit 1; }
mkdir -p "$W/inputs/kc"
python3 "$D/tooling/k273/decompress-kernelcache.py" "$IM4P" "$W/inputs/kc/kc273-mac17j.bin"
# The vma2 collection has no profile pin of its own: its size and filetype are checked instead (it is a reference, not an input).
python3 "$D/tooling/k273/decompress-kernelcache.py" "$VMA2" "$W/inputs/kc/kc273-vma2.bin" --sha256 ''
rm -rf "$W/ipsw"
export K273_INPUTS=$W/inputs K273_KC=$W/inputs/kc/kc273-mac17j.bin K273_KC_VMA2=$W/inputs/kc/kc273-vma2.bin
"$@"
