-- As `map_index_hash_change_panic.cy` for the `==` of the key in `get_or_put`.
type K:
    id int
type H:
    m Map[K, []str]
global g ?^H = none
global armed bool = false
fn (&K) hash() -> int:
    return 1
fn (&K) `==`(o K) -> bool:
    if armed:
        armed = false
        g.?.m = {}
    return self.id == o.id
h := ^H{m: {}}
g = h
h.m[K{id: 1}] = {'a'}
armed = true
h.m.get_or_put(K{id: 1}, {}).append('b')

--cytest: panic
--panic: Cannot change `g.?.m` while a call or a loop up the stack borrows `h.m`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:9 K.==:
--        g.?.m = {}
--        ^
--core:4945:16 AutoEq[K]:
--        return a == b
--               ^
--core:4026:12 HashMap.find_slot:
--        if EQ(self._keys[slot], key):
--           ^
--core:3909:13 HashMap.get_or_put:
--    slot := self.find_slot(key)
--            ^
--core:3682:16 Map.get_or_put:
--        return self.base.get_or_put(key, val)
--               ^
--@MainPath():19:1 main:
--h.m.get_or_put(K{id: 1}, {}).append('b')
--^
