"""Splits the samples under a function by the callee it was in.

    python3 src/tools/profile/children.py <profile.xml> <function>...

`<self>` counts the samples in the function itself.
"""
import collections, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stacks as st

stacks = st.load(sys.argv[1])
for target in sys.argv[2:]:
    ch = collections.Counter()
    n = 0
    for names in stacks:
        if target not in names:
            continue
        n += 1
        i = names.index(target)
        ch[names[i - 1] if i > 0 else '<self>'] += 1
    print('==', target, n)
    for k, c in ch.most_common(15):
        print('  ', c, k[:120])
