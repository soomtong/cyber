-- The call takes the map out of its place: a change that the `hash` of the key makes there would be lost (N-149).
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
mode = 1
g.?.c.get_or_put(K{id: 1}, {}).append('b'.repeat(40))

--cytest: panic
--panic: Cannot change `g.?.c` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:9 K.hash:
--        g.?.c[K{id: 7}] = {'z'.repeat(40)}
--        ^
--core:5043:28 AutoHash[K]:
--                    return key.hash()
--                           ^
--core:4154:13 HashMap.find_slot:
--    hash := HASH(key)
--            ^
--core:4045:13 HashMap.get_or_put:
--    slot := self.find_slot(key)
--            ^
--core:3818:16 Map.get_or_put:
--        return self.base.get_or_put(key, val)
--               ^
--@MainPath():20:1 main:
--g.?.c.get_or_put(K{id: 1}, {}).append('b'.repeat(40))
--^
