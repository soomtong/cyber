-- The `scope d ^Dyn[T]` argument of a trait method, which the caller holds like that of a function.
type T trait:
    fn its() -> scope [&]str
type S trait:
    fn sel(scope d ^Dyn[T]) -> scope [&]str
    fn swap(scope d ^Dyn[T], b ^B) -> scope [&]str
type E:
    with T
    xs []str
fn (scope &E) its() -> scope [&]str: return self.xs.span()
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaa', s + 'bbbbbbbbbbbbbbbbbbbbbbbb'}}
type B:
    d ^Dyn[T]
type P:
    with S
    n int
fn (&P) sel(scope d ^Dyn[T]) -> scope [&]str: return d.its()
fn (&P) swap(scope d ^Dyn[T], b ^B) -> scope [&]str:
    b.d = mk('n')
    return d.its()
fn f(s ^Dyn[S]):
    -- A temporary.
    for s.sel(mk('q')) |x|: print(x)
    print(s.sel(mk('r'))[1])
    -- The loop, then the method, replaces the only reference.
    b := ^B{d: mk('s')}
    for s.sel(b.d) |x|:
        b.d = mk('n')
        print(x)
    b.d = mk('t')
    for s.swap(b.d, b) |x|: print(x)
f(^P{n: 1})

--cytest: pass
--qaaaaaaaaaaaaaaaaaaaaaaaa
--qbbbbbbbbbbbbbbbbbbbbbbbb
--rbbbbbbbbbbbbbbbbbbbbbbbb
--saaaaaaaaaaaaaaaaaaaaaaaa
--sbbbbbbbbbbbbbbbbbbbbbbbb
--taaaaaaaaaaaaaaaaaaaaaaaa
--tbbbbbbbbbbbbbbbbbbbbbbbb
