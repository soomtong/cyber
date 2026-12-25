-- An argument that changes the object, or replaces the reference, runs before the object is marked (N-158).
type Fst trait:
    fn items() -> scope [&]str
    fn first() -> scope &str
    fn put(s str, n int)
    fn cnt() -> int
    fn cnt2(n int) -> int
    fn name() -> str
    fn try1() -> !int
type L:
    xs []str
type H:
    with Fst
    xs []str
    log ^L
fn (scope &H) items() -> scope [&]str: return self.xs.span()
fn (scope &H) first() -> scope &str: return &self.xs[0]
fn (&H) put(s str, n int): self.log.xs += s
fn (&H) cnt() -> int: return self.xs.len()
fn (&H) name() -> str: return self.xs[0]
fn (&H) try1() -> !int: return error.Bad
fn mk(c str) -> ^H: return ^H{xs: {c.repeat(3), c.repeat(2)}, log: ^L{xs: {}}}
fn grow(h ^H) -> int:
    h.xs += 'g'
    return h.xs.len()
fn (&H) cnt2(n int) -> int: return self.xs.len()*10 + n
fn swap(p &&^Dyn[Fst]) -> int:
    p.* = ^H{xs: {}, log: ^L{xs: {}}}
    return 1
fn go(d_ ^Dyn[Fst], h ^H):
    var d ^Dyn[Fst] = d_
    d.put(d.name(), d.cnt2(d.cnt2(grow(h))))
    print(h.log.xs.len())
    d.put('s', grow(h))
    print(h.xs.len())
    -- The method runs on the object that `d` had.
    d.put('s', swap(&&d))
    print(h.log.xs.len())
    print(d.cnt())
h := mk('a')
go(h, h)

--cytest: pass
--1
--4
--3
--0
