"""Prepare a fresh, pinned Mesa tree for a host-only public GPU build experiment.

No device access. Reject unknown source revisions and changed trees. This is a
compatibility candidate, not a validated replacement for the original GPU stack.
"""
import argparse
import difflib
import json
import re
import subprocess
from pathlib import Path


def run(*args):
    subprocess.run([str(a) for a in args], check=True)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--framework', type=Path, required=True)
    p.add_argument('--mesa', type=Path, required=True)
    p.add_argument('--patch-out', type=Path, required=True)
    a = p.parse_args()
    pins = json.loads((a.framework / 'scripts/data/adreno-compiler-inputs.json').read_text())
    head = subprocess.check_output(['git', '-C', str(a.mesa), 'rev-parse', 'HEAD'], text=True).strip()
    dirty = subprocess.check_output(['git', '-C', str(a.mesa), 'status', '--porcelain'], text=True)
    if head != pins['mesa']['commit'] or dirty:
        p.error('Mesa must be a clean checkout at the exact framework pin')
    for patch in pins['patches']:
        run('git', '-C', a.mesa, 'apply', a.framework / patch)
    rel = 'src/freedreno/vulkan/tu_knl_darwin.cc'
    src = a.mesa / rel
    before = src.read_text()
    text = before
    # Piano's ABI v2 has selectors 1..16. Never invent the newer driver's
    # selectors or send requests for methods it does not implement.
    decl = 'static NativeAdrenoAbiPriority dw_priority;\nstatic bool dw_priority_known;'
    if text.count(decl) != 1:
        raise RuntimeError('priority declarations changed; review the adapter')
    text = text.replace(decl, '/* Legacy piano ABI: no kernel priority or note methods. */')
    start = text.index('   /* Normal until Metal queues publish their current requests.')
    end = text.index('   return VK_SUCCESS;', start)
    if 'NativeAdrenoMethodSetPriority' not in text[start:end]:
        raise RuntimeError('priority initialization changed')
    text = text[:start] + text[end:]
    for function, body in (
        ('tu_darwin_set_priority', '   (void)foreground;\n   (void)background;\n   return false;'),
        ('tu_darwin_note', '   (void)kind;\n   (void)words;\n   (void)count;\n   return false;'),
    ):
        pattern = r'(?ms)(^' + function + r'\([^\n]*\)\n\{\n).*?^}'
        text, count = re.subn(pattern, lambda m: m[1] + body + '\n}', text)
        if count != 1:
            raise RuntimeError(function + ': expected exactly one function body')
    forbidden = ('NativeAdrenoMethodSetPriority', 'NativeAdrenoMethodNote',
                 'NativeAdrenoAbiPriority', 'NativeAdrenoAbiNote', 'NativeAdrenoNoteWords')
    code = re.sub(r'/\*.*?\*/|//[^\n]*|"(?:\\.|[^"\\])*"', ' ', text, flags=re.S)
    if any(re.search(r'\b' + name + r'\b', code) for name in forbidden):
        raise RuntimeError('unsupported ABI calls remain')
    a.patch_out.parent.mkdir(parents=True, exist_ok=True)
    a.patch_out.write_text(''.join(difflib.unified_diff(before.splitlines(True), text.splitlines(True),
                                                       fromfile='a/' + rel, tofile='b/' + rel)), newline='\n')
    src.write_text(text, newline='\n')
    print('Prepared all recorded Mesa patches plus explicit unsupported priority/note refusals.')


if __name__ == '__main__':
    main()
