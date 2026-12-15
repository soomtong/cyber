"""Callers of a leaf function in the samples under a function.

    python3 src/tools/profile/callers.py <profile.xml> <function> <leaf> [depth] [--skip-alloc]

Prints the `depth` (default 3) frames above the leaf. `--skip-alloc` passes over allocator and container frames
(`mem.`, `array_list`, `heap.`, `mem_account`, `multi_array`) to show who allocates.
"""
import collections, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stacks as st

args = [a for a in sys.argv[1:] if a != '--skip-alloc']
skip_alloc = len(args) != len(sys.argv) - 1
stacks = st.load(args[0])
target, leaf = args[1], args[2]
depth = int(args[3]) if len(args) > 3 else (2 if skip_alloc else 3)
alloc_frames = ('mem.', 'array_list', 'heap.', 'mem_account', 'multi_array')
c = collections.Counter()
for names in stacks:
    if target not in names or names[0] != leaf:
        continue
    above = names[1:]
    if skip_alloc:
        above = [s for s in above if not s.startswith(alloc_frames)]
    c[' < '.join(s[:60] for s in above[:depth])] += 1
for k, v in c.most_common(30):
    print(v, k)
