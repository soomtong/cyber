-- The target of the reference in the map is marked too, for a key type with a `hash`.
type N:
    xs []str
    next ?^N
type K:
    s str
fn (&K) hash() -> int:
    return self.s.len()
type H:
    m Map[K, ^N]
global g ^H = ^H{m: {}}
g.m[K{s: 'a1'}] = ^N{xs: {}, next: ^N{xs: {'y%{1}'}, next: none}}
fn first(scope n &N) -> scope &str:
    return &n.xs[0]
fn change(s &str):
    g.m[K{s: 'a1'}].next = none
    print(s.*)
k := K{s: 'a%{1}'}
change(first(g.m[k].next.?))

--cytest: panic
--panic: Cannot change `g.m[K{s: 'a1'}].next` while a call or a loop up the stack borrows `g.m[k].next.?`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():16:5 change:
--    g.m[K{s: 'a1'}].next = none
--    ^
--@MainPath():19:1 main:
--change(first(g.m[k].next.?))
--^
