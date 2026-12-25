-- As `map_index_hash_change_panic.cy` for a map in an `Array` that the `hash` of the key empties.
type K:
    id int
global g Array[Map[K, []str]] = {}
global armed bool = false
fn (&K) hash() -> int:
    if armed:
        armed = false
        g = {}
    return self.id
g.append({})
g[0][K{id: 1}] = {'a'}
armed = true
g[0][K{id: 1}].append('b')

--cytest: panic
--panic: Cannot change `g` while a call or a loop up the stack borrows `g[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:9 K.hash:
--        g = {}
--        ^
--core:4906:28 AutoHash[K]:
--                    return key.hash()
--                           ^
--core:4018:13 HashMap.find_slot:
--    hash := HASH(key)
--            ^
--core:3897:13 HashMap.@index_addr:
--    slot := self.find_slot(key)
--            ^
--core:3670:16 Map.@index_addr:
--        return self.base.@index_addr(key)
--               ^
--@MainPath():14:1 main:
--g[0][K{id: 1}].append('b')
--^
