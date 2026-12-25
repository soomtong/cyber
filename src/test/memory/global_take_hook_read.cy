-- A hook that reads the taken place sees the empty map, and the place can be changed after the call (N-149).
type K:
    id int
type N:
    with NoCopy
    c Map[K, []str]
global g ?^N = none
global mode int = 0
fn (&K) hash() -> int:
    if mode == 1:
        mode = 0
        g.?.c[K{id: 7}] = {'z'.repeat(40)}
    else mode == 2:
        mode = 0
        print("in hash: %{g.?.c.size()}")
    return self.id
g = ^N{c: {}}
g.?.c[K{id: 1}] = {'a'.repeat(40)}
mode = 2
g.?.c.get_or_put(K{id: 1}, {}).append('b')
g.?.c[K{id: 2}] = {'c'}
g.?.c.remove(K{id: 1})
print(g.?.c.size())
print(g.?.c[K{id: 2}])

--cytest: pass
--in hash: 0
--1
--{'c'}
