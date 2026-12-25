-- A `scope` call on an element of another `scope` call's span records what the first call borrows (N-43).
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
    s := hh.elems()[0].tags.span()
    h2.es = {}
    print(s[0])

h := mk()
pick(h, h)

--cytest: panic
--panic: Cannot change `h2.es` while a local borrows `hh`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():27:5 pick:
--    h2.es = {}
--    ^
--@MainPath():31:1 main:
--pick(h, h)
--^
