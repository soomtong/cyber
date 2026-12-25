type K:
    id int

type H:
    m Map[K, []str]

global g ?^H = none
global armed int = 0

fn (&K) hash() -> int:
    if armed == 1:
        armed = 0
        g.?.m = {}
    return self.id

h := ^H{m: {}}
g = h
h.m[K{id: 1}] = {'a'.repeat(40)}
armed = 1
h.m[K{id: 1}].append('b'.repeat(40))
print(h.m.size())
