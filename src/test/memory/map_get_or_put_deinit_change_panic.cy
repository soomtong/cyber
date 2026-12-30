-- `get_or_put` drops the value that it does not put, and the `@deinit` of that value replaces the map (N-142).
type K:
    id int
global armed int = 0
fn k(id int) -> K:
    return K{id: id}
type V:
    n int
type R:
    m Map[K, V]
global gr ?^R = none
fn (&K) hash() -> int:
    return self.id
fn (&&V) @deinit():
    if armed == 1:
        armed = 0
        gr.?.m = {}
fn (&V) @copy() -> V:
    return V{n: self.n}
h := ^R{m: {}}
gr = h
h.m[k(1)] = V{n: 1}
armed = 1
h.m.get_or_put(k(1), V{n: 2}).n += 5

--cytest: panic
--panic: Cannot change `gr.?.m` while a call or a loop up the stack borrows `h.m`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():17:9 V.@deinit:
--        gr.?.m = {}
--        ^
--core:5211:9 @destruct[V]:
--        val.@deinit()
--        ^
--core:4279:1 HashMap.get_or_put:
--fn (scope &&HashMap[]) get_or_put(key K, val V) -> scope &&V:
--^
--core:4035:16 Map.get_or_put:
--        return self.base.get_or_put(key, move val)
--               ^
--@MainPath():24:1 main:
--h.m.get_or_put(k(1), V{n: 2}).n += 5
--^
