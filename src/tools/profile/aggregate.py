"""Inclusive and self sample counts per function.

    python3 src/tools/profile/aggregate.py <profile.xml> [name-substring]

The substring filters the inclusive list.
"""
import collections, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stacks as st

stacks = st.load(sys.argv[1])
pat = sys.argv[2] if len(sys.argv) > 2 else None
incl = collections.Counter()
selfc = collections.Counter()
for names in stacks:
    selfc[names[0]] += 1
    for n in set(names):
        incl[n] += 1
print('total', len(stacks))
print('--- inclusive')
for n, c in incl.most_common(400):
    if pat is None or pat in n:
        print(c, n[:150])
print('--- self')
for n, c in selfc.most_common(40):
    print(c, n[:150])
