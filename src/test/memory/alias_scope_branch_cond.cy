use test

-- Borrows read through `scope` calls in branches and in the condition of `if` and `while` (N-43). The hidden locals of
-- a condition end with it, so the body can change what the condition borrowed.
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
    return ^H{xs={'a'.repeat(30), 'b'.repeat(30)}, es={E{name='n'.repeat(30), tags={'t'.repeat(30)}}}}

global G H = H{xs={'g'}, es={E{name='ge', tags={'gt'}}}}

fn show(s &str) -> str:
    return s.*

fn reads(hh ^H, c bool, n int):
    r := if (c) &hh.items()[0] else &hh.items()[1]
    a := &hh.fst().*
    b := &hh.efst().name
    s := hh.elems()[0].tags.span()
    t := switch n:
        case 0 => &hh.items()[1]
        else => &hh.fst().*
    var x ?&str = none
    u := x ?else &hh.items()[0]
    test.eq('a'.repeat(30), r.*)
    test.eq('a'.repeat(30), a.*)
    test.eq('n'.repeat(30), b.*)
    test.eq('t'.repeat(30), s[0])
    test.eq('b'.repeat(30), t.*)
    test.eq('a'.repeat(30), u.*)
    hh.xs = {'q'}
    test.eq('q', hh.items()[0])
    test.eq('g', G.items()[0])
    test.eq('g', G.fst().*)
    test.eq('ge', (if (c) &G.es[0].name else &G.xs[0]).*)
    -- A branch value that borrows into the global, used in the condition only.
    a2 := 'a2'
    b2 := 'b2'
    k := if ((if (c) &G.xs[0] else &G.es[0].name).len() > 3) &a2 else &b2
    test.eq('b2', k.*)
    test.eq('g', show(if (c) &G.items()[0] else &G.fst().*))

fn conds(hh ^H, h2 ^H):
    while hh.items().len() < 4:
        h2.xs = h2.xs + {'w'}
    test.eq(4, hh.items().len())
    if hh.items().len() == 4:
        h2.xs = {'i'}
    test.eq(1, hh.items().len())
    while hh.fst().len() < 5:
        h2.xs = {h2.xs[0] + 'f'}
    test.eq('iffff', hh.fst().*)

h := mk()
reads(h, true, 0)
conds(h, h)

--cytest: pass
