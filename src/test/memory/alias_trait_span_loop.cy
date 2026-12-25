-- Loops over the span of a trait object that do not change the object, and a new value of the reference in the body,
-- which the loop outlives: it holds the object (N-43).
type Fst trait:
    fn items() -> scope [&]str
    fn cnt() -> int

type H:
    with Fst
    xs []str

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn (&H) cnt() -> int:
    return self.xs.len()

fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}

type Box:
    d ^Dyn[Fst]

fn each(d ^Dyn[Fst], h2 ^H):
    for d.items() |x|:
        for d.items() |y|:
            print(x.len() + y.len() + d.cnt())
    for d.items() |x|:
        if x.len() == 30: break
    -- The marks of the loops ended.
    h2.xs = {'zz'}
    print(d.cnt())

fn replaced():
    var d ^Dyn[Fst] = mk('b')
    for d.items() |x|:
        d = mk('c')
        print(x)
    print(d.items()[0])

fn field(b ^Box, b2 ^Box):
    for b.d.items() |x|:
        b2.d = mk('e')
        print(x)

fn made() -> ^Dyn[Fst]:
    print('made')
    return mk('f')

h := mk('a')
each(h, h)
replaced()
b := ^Box{d: mk('d')}
field(b, b)
for made().items()[1..] |x|:
    print(x)

--cytest: pass
--62
--52
--52
--42
--1
--bbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
--bbbbbbbbbbbbbbbbbbbb
--cccccccccccccccccccccccccccccc
--dddddddddddddddddddddddddddddd
--dddddddddddddddddddd
--made
--ffffffffffffffffffff
