# Updates the `--core:<line>:<col>` positions in the expected outputs of `src/test` after an edit of
# `src/builtins/core.cy`. The new lines come from a diff of the edited file against the committed one. Run it once from
# the repository root, after editing core and before committing. A second run shifts the lines again.
import difflib, re, subprocess, sys, pathlib
old = subprocess.run(['git','show','HEAD:src/builtins/core.cy'],capture_output=True,text=True).stdout.splitlines()
new = open('src/builtins/core.cy').read().splitlines()
m = {}
for tag,i1,i2,j1,j2 in difflib.SequenceMatcher(None,old,new,autojunk=False).get_opcodes():
    if tag=='equal':
        for k in range(i2-i1): m[i1+k+1]=j1+k+1
pat = re.compile(r'(--core:)(\d+)(:\d+)')
changed=0
for p in pathlib.Path('src/test').rglob('*.cy'):
    s=p.read_text()
    if '--core:' not in s: continue
    def f(mo):
        n=int(mo.group(2))
        if n not in m: print('unmapped',p,n); return mo.group(0)
        return mo.group(1)+str(m[n])+mo.group(3)
    t=pat.sub(f,s)
    if t!=s: p.write_text(t); changed+=1
print('changed',changed)
