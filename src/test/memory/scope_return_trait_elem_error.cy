-- A `scope` method that returns `&T` can not return an element of what a method of a `^Dyn[T]` field returns
-- (N-158 review).
type Fst trait:
    fn items() -> scope [&]str
    fn first() -> scope &str
    fn put(s str, n int)
    fn cnt() -> int
    fn name() -> str
    fn wipe()
    fn wipeg() -> int
    fn bad() -> !int
    fn wbad() -> !int
    fn res() -> scope ![&]str
    fn opt() -> scope ?[&]str
    fn sel(scope o [&]str) -> scope [&]str
    fn me() -> ^H
    fn cb(f Func[fn() -> int]) -> int
    fn ov(n int) -> int
    fn ov(s str) -> int
    fn rec(n int) -> int
    fn boom()
type H:
    with Fst
    xs []str
    log ^L
type L:
    xs []str
global g ^H = mk('g')
fn (scope &H) items() -> scope [&]str: return self.xs.span()
fn (scope &H) first() -> scope &str: return &self.xs[0]
fn (&H) put(s str, n int): self.log.xs += s
fn (&H) cnt() -> int: return self.xs.len()
fn (&H) name() -> str: return self.xs[0]
fn (&H) wipe(): 
    self.log.xs = {}
fn (&H) wipeg() -> int:
    g = mk('n')
    return self.xs.len()
fn (&H) bad() -> !int: return error.Bad
fn (&H) wbad() -> !int:
    x := self.bad()!
    return x
fn (scope &H) res() -> scope ![&]str:
    if self.xs.len() == 0: return error.Empty
    return self.xs.span()
fn (scope &H) opt() -> scope ?[&]str:
    if self.xs.len() == 0: return none
    return self.xs.span()
fn (&H) sel(scope o [&]str) -> scope [&]str: return o
fn (&H) me() -> ^H: return ^H{xs: self.xs, log: self.log}
fn (&H) cb(f Func[fn() -> int]) -> int:
    n := f()
    return n + self.xs.len()
fn (&H) ov(n int) -> int: return n + self.xs.len()
fn (&H) ov(s str) -> int: return s.len() + self.xs.len()
fn (&H) rec(n int) -> int:
    if n == 0: return self.xs.len()
    return self.rec(n - 1) + 1
fn (&H) boom(): panic('boom')
fn mk(c str) -> ^H: return ^H{xs: {c.repeat(30), c.repeat(20)}, log: ^L{xs: {}}}
fn grow(h ^H) -> int:
    h.xs += 'grown'.repeat(3)
    return h.xs.len()
fn set(h ^H) -> int:
    h.xs = {'zz'.repeat(3)}
    return 0
fn sets(h ^H) -> str:
    h.xs = {'yy'.repeat(3)}
    return 'w'
fn say(s str) -> int:
    print(s)
    return 0
fn swap(p &&^Dyn[Fst]) -> int:
    p.* = mk('s')
    return 0
fn mkd(c str) -> ^Dyn[Fst]:
    print('mk' + c)
    return mk(c)
type Box:
    d ^Dyn[Fst]
    o ?^Dyn[Fst]
    ds []^Dyn[Fst]
type BX:
    d ^Dyn[Fst]
    ds []^Dyn[Fst]
fn (scope &BX) go() -> scope &str:
    return &self.d.items()[0]
fn ff(b ^BX, h ^H):
    r := b.go()
    _ = set(h)
    print(r.*)
h := mk('a')
ff(^BX{d: h, ds: {h}}, h)

--cytest: error
--CompileError: Cannot tell which value the returned borrow points into.
--
--@MainPath():87:5:
--    return &self.d.items()[0]
--    ^~~~~~~~~~~~~~~~~~~~~~~~~
--
