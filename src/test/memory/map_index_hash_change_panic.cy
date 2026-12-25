-- The `hash` of a key replaces the map that is being indexed (N-142): the entry was then looked up in freed memory.
type K:
    id int

type H:
    m Map[K, []str]

global g ?^H = none
global armed bool = false

fn (&K) hash() -> int:
    if armed:
        armed = false
        g.?.m = {}
    return self.id

h := ^H{m: {}}
g = h
h.m[K{id: 1}] = {'a'}
armed = true
h.m[K{id: 1}].append('b')

--cytest: panic
--panic: Cannot change `g.?.m` while a call or a loop up the stack borrows `h.m`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():14:9 K.hash:
--        g.?.m = {}
--        ^
--core:4803:28 AutoHash[K]:
--                    return key.hash()
--                           ^
--core:3915:13 HashMap.find_slot:
--    hash := HASH(key)
--            ^
--core:3808:13 HashMap.@index_addr:
--    slot := self.find_slot(key)
--            ^
--core:3581:16 Map.@index_addr:
--        return self.base.@index_addr(key)
--               ^
--@MainPath():21:1 main:
--h.m[K{id: 1}].append('b')
--^
