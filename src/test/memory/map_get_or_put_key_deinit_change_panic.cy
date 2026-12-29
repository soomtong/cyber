-- As `map_index_key_deinit_change_panic.cy` for `get_or_put`.
type K:
    id int
type H:
    with NoCopy
    m Map[K, []str]
global g ?^H = none
global armed int = 0
fn (&K) hash() -> int:
    return self.id
fn (&&K) @deinit():
    if armed > 0:
        armed -= 1
        if armed > 0: return
        g.?.m = {}
fn (&K) @copy() -> K:
    return K{id: self.id}
h := ^H{m: {}}
g = h
h.m[K{id: 1}] = {'a'.repeat(40)}
armed = 5
h.m.get_or_put(K{id: 1}, {}).append("b".repeat(40))

--cytest: panic
--panic: Cannot change `g.?.m` while a call or a loop up the stack borrows `h.m`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():15:9 K.@deinit:
--        g.?.m = {}
--        ^
--core:5161:9 @destruct[K]:
--        val.@deinit()
--        ^
--core:4248:1 HashMap.get_or_put:
--fn (scope &&HashMap[]) get_or_put(key K, val V) -> scope &&V:
--^
--core:4002:20 Map.get_or_put:
--            return self.base.get_or_put(move key, val)
--                   ^
--@MainPath():22:1 main:
--h.m.get_or_put(K{id: 1}, {}).append("b".repeat(40))
--^
