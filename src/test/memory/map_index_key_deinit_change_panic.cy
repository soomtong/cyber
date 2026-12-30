-- The map drops the key of `m[k]` after it found the entry, and the last `@deinit` of the key replaces the map (N-142).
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
h.m[K{id: 1}].append('b'.repeat(40))

--cytest: panic
--panic: Cannot change `g.?.m` while a call or a loop up the stack borrows `h.m`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():15:9 K.@deinit:
--        g.?.m = {}
--        ^
--core:5211:9 @destruct[K]:
--        val.@deinit()
--        ^
--core:4267:1 HashMap.@index_addr:
--fn (scope &HashMap[]) @index_addr(key K) -> scope &V:
--^
--core:4021:16 Map.@index_addr:
--        return self.base.@index_addr(move key)
--               ^
--@MainPath():22:1 main:
--h.m[K{id: 1}].append('b'.repeat(40))
--^
