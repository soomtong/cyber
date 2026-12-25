-- An element of a `scope` call's span given by the default of `?else` records what the call borrows (N-43).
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

fn (scope &H) fst() -> scope &str:
    return &self.xs[0]

fn (scope &H) efst() -> scope &E:
    return &self.es[0]

fn mk() -> ^H:
    return ^H{xs: {'a'.repeat(30), 'b'.repeat(30)}, es: {E{name: 'n'.repeat(30), tags: {'t'.repeat(30)}}}}

fn pick(hh ^H, h2 ^H):
    var x ?&str = none
    r := x ?else &hh.items()[0]
    h2.xs = {'zz'}
    print(r.*)

h := mk()
pick(h, h)

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `hh`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():28:5 pick:
--    h2.xs = {'zz'}
--    ^
--@MainPath():32:1 main:
--pick(h, h)
--^
