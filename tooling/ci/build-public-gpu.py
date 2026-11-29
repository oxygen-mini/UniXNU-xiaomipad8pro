#!/usr/bin/env python3
"""Build an experimental public-source GPU userspace stack; never access a device.

This deliberately uses a separate framework checkout. A successful build is not
hardware qualification and must not replace a working tablet stack automatically.
"""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

FRAMEWORK = 'fdf81eaa832ce5c850d3c53c698407aa722a4653'
REPO = Path(__file__).resolve().parents[2]
WORK = Path(os.environ['GPU_WORK']).resolve()
F = WORK / 'framework'
OUT = WORK / 'artifacts'


def run(*args, **kwargs):
    subprocess.run([str(a) for a in args], check=True, **kwargs)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    if F.exists():
        raise SystemExit('Use a fresh GPU_WORK; preserve previous build evidence')
    F.mkdir(parents=True)
    run('git', 'init', '-q', F)
    run('git', '-C', F, 'fetch', '--depth=1', 'https://github.com/UniXNU/UniXNU.git', FRAMEWORK)
    run('git', '-C', F, 'checkout', '--detach', 'FETCH_HEAD')
    run('git', '-C', F, 'submodule', 'update', '--init', '--depth=1', '--', 'drivers/AdrenoMetal', 'kits/AdrenoPM4')
    sys.path.insert(0, str(F / 'scripts'))
    spec = importlib.util.spec_from_file_location('public_runtime', F / 'scripts/build-boot-runtime.py')
    runtime = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(runtime)
    pinfile = F / 'scripts/data/adreno-compiler-inputs.json'
    pins = json.loads(pinfile.read_text())
    mesa = F / '.cache/mesa-work'
    runtime.checkout(mesa, pins['mesa'])
    adapter = F / 'patches/mesa/piano-legacy-abi2.patch'
    run(sys.executable, REPO / 'tooling/metal/prepare-gpu-mesa-compat.py',
        '--framework', F, '--mesa', mesa, '--patch-out', adapter)
    # Keep the adapter in the same strict recorded-patch identity checks as the
    # public framework patches, so an unknown source edit still fails closed.
    pins['patches'].append('patches/mesa/piano-legacy-abi2.patch')
    pinfile.write_text(json.dumps(pins, indent=2) + '\n')
    abi = REPO / 'package/PianoA830/adreno830/NativeAdrenoABI.h'
    compat = REPO / 'tooling/metal/turnip-a830/NativeAdrenoABICompat.h'
    inc = F / 'drivers/Adreno740'
    inc.mkdir(exist_ok=True)
    shutil.copyfile(abi, inc / 'NativeAdrenoABI.v2.h')
    shutil.copyfile(compat, inc / 'NativeAdrenoABICompat.h')
    (inc / 'NativeAdrenoABI.h').write_text('#include "NativeAdrenoABI.v2.h"\n#include "NativeAdrenoABICompat.h"\n')
    # Upstream's build_plugin reuses the already patched Mesa source after
    # validating it; it also fetches the exact public translator source pin.
    result = runtime.build_plugin('macos27')
    OUT.mkdir()
    archive = shutil.make_archive(str(OUT / 'piano-public-gpu-candidate'), 'gztar', result)
    shutil.copyfile(adapter, OUT / adapter.name)
    info = {
        'status': 'HOST_BUILD_ONLY_NOT_DEVICE_QUALIFIED',
        'framework': FRAMEWORK,
        'adreno_metal': subprocess.check_output(['git', '-C', str(F / 'drivers/AdrenoMetal'), 'rev-parse', 'HEAD'], text=True).strip(),
        'device_abi_sha256': digest(abi), 'compat_header_sha256': digest(compat),
        'adapter_sha256': digest(adapter), 'archive_sha256': digest(Path(archive)),
        'unsupported_optional_methods': ['priority', 'note'],
        'kernel_changes': False,
    }
    (OUT / 'BUILD-INFO.json').write_text(json.dumps(info, indent=2) + '\n')
    print(json.dumps(info, indent=2))


if __name__ == '__main__':
    main()
