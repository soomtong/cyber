-- A `HashMap` with a hash function of the program, which replaces the map (N-142). The key type has no hook.
type H:
    with NoCopy
    m HashMap[int, []str, my_hash, my_eq]
global g ?^H = none
global armed bool = false
fn my_hash(k int) -> int:
    if armed:
        armed = false
        g.?.m = {}
    return k
fn my_eq(a int, b int) -> bool:
    return a == b
h := ^H{m: {}}
g = h
h.m[1] = {'a'.repeat(40)}
armed = true
h.m[1].append('b'.repeat(40))

--cytest: panic
--panic: Cannot change `g.?.m` while a call or a loop up the stack borrows `h.m`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():10:9 my_hash:
--        g.?.m = {}
--        ^
--core:4018:13 HashMap.find_slot:
--    hash := HASH(key)
--            ^
--core:3897:13 HashMap.@index_addr:
--    slot := self.find_slot(key)
--            ^
--@MainPath():18:1 main:
--h.m[1].append('b'.repeat(40))
--^
