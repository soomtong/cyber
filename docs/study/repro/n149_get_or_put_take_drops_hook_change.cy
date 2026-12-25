-- 고침(2026-12-23, 0.5.14 뒤): `g.?.c = {}`에서 'Cannot change `g.?.c` while a call or a loop up the stack borrows it ...' panic
type K:
    id int
type N:
    with NoCopy
    c Map[K, []str]
global g ?^N = none
global armed bool = false
global junk []str = {}
fn (&K) hash() -> int:
    if armed:
        armed = false
        g.?.c = {}
        g.?.c[K{id: 7}] = {'z'.repeat(40)}
        for 0..64 |i|: junk.append('j'.repeat(40))
        print("in hash: size=%{g.?.c.size()} has7=%{g.?.c.contains(K{id: 7})}")
    return self.id
g = ^N{c: {}}
g.?.c[K{id: 1}] = {'a'.repeat(40)}
armed = true
g.?.c.get_or_put(K{id: 1}, {}).append('b'.repeat(40))
print("after: size=%{g.?.c.size()} has1=%{g.?.c.contains(K{id: 1})} has7=%{g.?.c.contains(K{id: 7})}")
if g.?.c.contains(K{id: 1}): print(g.?.c[K{id: 1}])
if g.?.c.contains(K{id: 7}): print(g.?.c[K{id: 7}])
