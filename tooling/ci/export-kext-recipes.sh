#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Package what an OFFLINE kext build needs, so the kexts no longer depend on this runner's Xcode:
#   - the two kernel compile records tooling/k27/build-native-kext.py reads
#     (<obj>/iokit/DEVELOPMENT/IOPlatformExpert.cpo.json for C++, <obj>/bsd/DEVELOPMENT/bsd_init.o.json for C).
#     Each names the compiler, the target triple and the include directories of the kernel's own build.
#   - the headers those recipes include: the tree's out/x12377/{storage-abi,xnu} and the fakeroot's usr/local/include.
# Everything here is text (JSON and headers) or Apple OSS headers; no Apple binary is added.
#
#   tooling/ci/export-kext-recipes.sh      -> $OUT/kext-recipes.tar.gz
#   Environment: WORK, OUT, K27_DIR as tooling/ci/k27-kernel.sh.
set -euo pipefail
D=$(cd "$(dirname "$0")/../.." && pwd)
WORK=${WORK:-$PWD/out/ci}; OUT=${OUT:-$WORK/out}; M=${K27_DIR:-$WORK/k27-tree}
X=$M/out/x12377
OBJ=$X/build/xnu/k27-native-obj/DEVELOPMENT_ARM64_BCM2837
mkdir -p "$OUT"

[ -f "$OBJ/iokit/DEVELOPMENT/IOPlatformExpert.cpo.json" ] || { echo "no $OBJ/iokit/DEVELOPMENT/IOPlatformExpert.cpo.json (run tooling/ci/k27-kernel.sh platform kernel first)" >&2; exit 1; }
[ -f "$OBJ/bsd/DEVELOPMENT/bsd_init.o.json" ] || { echo "no $OBJ/bsd/DEVELOPMENT/bsd_init.o.json" >&2; exit 1; }

S=$WORK/kext-recipes
rm -rf "$S"; mkdir -p "$S/obj/iokit/DEVELOPMENT" "$S/obj/bsd/DEVELOPMENT"
cp "$OBJ/iokit/DEVELOPMENT/IOPlatformExpert.cpo.json" "$S/obj/iokit/DEVELOPMENT/"
cp "$OBJ/bsd/DEVELOPMENT/bsd_init.o.json" "$S/obj/bsd/DEVELOPMENT/"

# The include directories the recipes name, resolved through the tree once: the fakeroot (KERNEL_SDKROOT) and the
# generated header dirs. Record which of them exist so the offline side can rebuild the same -I list.
for dir in storage-abi/include xnu fakeroot/usr/local/include fakeroot/System/Library/Frameworks/Kernel.framework/Versions/A/PrivateHeaders; do
  if [ -d "$X/$dir" ]; then
    mkdir -p "$S/include/$(dirname "$dir")"
    cp -R "$X/$dir" "$S/include/$dir"
  fi
done

# What this package is for, and the exact recipe paths inside it, for the offline side to find them again.
# The .o.json files are a CONCATENATION of JSON records (one per compile command), which is why
# build-native-kext.py uses raw_decode and takes the first: json.loads would fail with "Extra data".
python3 - "$S" "$OBJ" <<'PY'
import json, sys
from pathlib import Path
stage, obj = Path(sys.argv[1]), sys.argv[2]


def first_record(path):
    text = path.read_text()
    return json.JSONDecoder().raw_decode(text)[0]


cpp = first_record(stage / 'obj/iokit/DEVELOPMENT/IOPlatformExpert.cpo.json')
c = first_record(stage / 'obj/bsd/DEVELOPMENT/bsd_init.o.json')
(stage / 'recipes.json').write_text(json.dumps({
    'built_on': obj,
    'cpp': {'record': 'obj/iokit/DEVELOPMENT/IOPlatformExpert.cpo.json',
            'compiler': cpp['arguments'][0], 'target': [a for a in cpp['arguments'] if a.startswith('--target=')][:1],
            'directory': cpp.get('directory')},
    'c': {'record': 'obj/bsd/DEVELOPMENT/bsd_init.o.json',
          'compiler': c['arguments'][0], 'target': [a for a in c['arguments'] if a.startswith('--target=')][:1],
          'directory': c.get('directory')},
    'include_root': 'include',
}, indent=1) + '\n')
print('recipes.json written: cpp', cpp['arguments'][0], '| c', c['arguments'][0])
PY

( cd "$S" && find . -type f | sort > "$WORK/kext-recipes.txt" )
tar -C "$S" -czf "$OUT/kext-recipes.tar.gz" -T "$WORK/kext-recipes.txt"
echo "kext-recipes.tar.gz: $(stat -f %z "$OUT/kext-recipes.tar.gz" 2>/dev/null || stat -c %s "$OUT/kext-recipes.tar.gz") bytes, $(wc -l < "$WORK/kext-recipes.txt") files"
shasum -a 256 "$OUT/kext-recipes.tar.gz"