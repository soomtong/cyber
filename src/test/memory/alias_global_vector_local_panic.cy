-- A local that borrows an element of a global `[N]T` marks the vector while it lives (N-51).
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

global GV [2]H = [2]H{H{xs: {'g'.repeat(30)}, es: {}}, H{xs: {'g'.repeat(30)}, es: {}}}

fn tk(r &str):
    GV[0] = H{xs: {}, es: {}}
    print(r.*)

fn pick():
    gg := &GV[0]
    tk(&gg.xs[0])

pick()

--cytest: panic
--panic: Cannot change `GV[0]` while a local borrows it, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():24:5 tk:
--    GV[0] = H{xs: {}, es: {}}
--    ^
--@MainPath():29:5 pick:
--    tk(&gg.xs[0])
--    ^
--@MainPath():31:1 main:
--pick()
--^
