"""Leaf functions of the samples under a function, leaving out the samples under any excluded function.

    python3 src/tools/profile/leaf.py <profile.xml> <function> [excluded-function...]
"""
import collections, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stacks as st

stacks = st.load(sys.argv[1])
target = sys.argv[2]
excl = sys.argv[3:]
c = collections.Counter()
n = 0
for names in stacks:
    if target not in names or any(e in names for e in excl):
        continue
    n += 1
    c[names[0]] += 1
print(n)
for k, v in c.most_common(40):
    print(v, k[:110])
