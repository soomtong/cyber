-- A local that borrows a global marks it while it lives: a borrow taken through the local points into what the global manages (N-51).
use test
type E:
    name str
    tags []str

type H:
    xs []str
    es []E

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn (scope &H) elems() -> scope [&]E:
    return self.es.span()

fn mk() -> ^H:
    return ^H{xs: {'a'.repeat(30), 'b'.repeat(30)}, es: {E{name: 'n'.repeat(30), tags: {'t'.repeat(30)}}}}

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}, es: {E{name: 'ge'.repeat(20), tags: {'gt'.repeat(20)}}}}

fn take(r &str):
    G.xs = {}
    print(r.*)

fn ok():
    gg := &G
    test.eq(2, gg.xs.len())
    xs := &G.xs
    test.eq(2, xs.len())
    G.xs = {'z'}
    test.eq(1, G.xs.len())

fn pick():
    gg := &G
    take(&gg.xs[0])

ok()
pick()

--cytest: panic
--panic: Cannot change `G.xs` while a local borrows `G`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():23:5 take:
--    G.xs = {}
--    ^
--@MainPath():36:5 pick:
--    take(&gg.xs[0])
--    ^
--@MainPath():39:1 main:
--pick()
--^
