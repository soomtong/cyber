-- The map is marked while a call holds what a `scope` call borrowed from it at a key that owns memory.
type N:
    xs []str
type H:
    m Map[str, ^N]
global g ^H = ^H{m: {}}
g.m['a1'] = ^N{xs: {'x%{1}'}}
fn via(scope n &^N) -> scope &str:
    return &n.xs[0]
fn clear(s &str):
    g.m = {}
    print(s.*)
s := 'a%{1}'
clear(via(&g.m[s]))

--cytest: panic
--panic: Cannot change `g.m` while a call or a loop up the stack borrows `g.m[s]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():11:5 clear:
--    g.m = {}
--    ^
--@MainPath():14:1 main:
--clear(via(&g.m[s]))
--^
