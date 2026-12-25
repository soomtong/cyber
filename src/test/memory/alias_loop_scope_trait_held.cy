-- A `scope d ^Dyn[T]` function releases its argument when it returns: the caller holds the object while the borrow lives.
type T trait:
    fn its() -> scope [&]str
type E:
    with T
    xs []str
fn (scope &E) its() -> scope [&]str: return self.xs.span()
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaa', s + 'bbbbbbbbbbbbbbbbbbbbbbbb'}}
fn god(scope d ^Dyn[T]) -> scope [&]str: return d.its()
fn gdb(scope d &^Dyn[T]) -> scope [&]str: return d.*.its()
fn gob(scope d &^E) -> scope [&]str: return d.*.its()
fn relay(scope d ^Dyn[T]) -> scope [&]str: return god(d)
type B:
    d ^Dyn[T]
fn swap(scope d ^Dyn[T], b ^B) -> scope [&]str:
    b.d = mk('n')
    return d.its()
global L ^Dyn[T] = mk('l')
fn f():
    -- The only reference is replaced while the loop runs.
    var d ^Dyn[T] = mk('q')
    for god(d) |x|:
        d = mk('n')
        print(x)
    b := ^B{d: mk('r')}
    c := b
    for god(b.d) |x|:
        c.d = mk('n')
        print(x)
    for god(L) |x|:
        L = mk('m')
        print(x)
    -- The function itself replaces it.
    b.d = mk('s')
    for swap(b.d, b) |x|: print(x)
    -- A temporary.
    for god(mk('t')) |x|: print(x)
    print(relay(mk('u'))[1])
    -- Elements, also with a computed index.
    ds := []^Dyn[T]{mk('v')}
    es := []^E{mk('w')}
    m := Map[str, ^E]{}
    m['a'] = mk('x')
    i := 1
    for god(ds[0]) |x|: print(x)
    for god(ds[i - 1]) |x|: print(x)
    for gdb(&ds[0]) |x|: print(x)
    for gob(&es[0]) |x|: print(x)
    for gob(&es[i - 1]) |x|: print(x)
    for gob(&m['a']) |x|: print(x)
f()

--cytest: pass
--qaaaaaaaaaaaaaaaaaaaaaaaa
--qbbbbbbbbbbbbbbbbbbbbbbbb
--raaaaaaaaaaaaaaaaaaaaaaaa
--rbbbbbbbbbbbbbbbbbbbbbbbb
--laaaaaaaaaaaaaaaaaaaaaaaa
--lbbbbbbbbbbbbbbbbbbbbbbbb
--saaaaaaaaaaaaaaaaaaaaaaaa
--sbbbbbbbbbbbbbbbbbbbbbbbb
--taaaaaaaaaaaaaaaaaaaaaaaa
--tbbbbbbbbbbbbbbbbbbbbbbbb
--ubbbbbbbbbbbbbbbbbbbbbbbb
--vaaaaaaaaaaaaaaaaaaaaaaaa
--vbbbbbbbbbbbbbbbbbbbbbbbb
--vaaaaaaaaaaaaaaaaaaaaaaaa
--vbbbbbbbbbbbbbbbbbbbbbbbb
--vaaaaaaaaaaaaaaaaaaaaaaaa
--vbbbbbbbbbbbbbbbbbbbbbbbb
--waaaaaaaaaaaaaaaaaaaaaaaa
--wbbbbbbbbbbbbbbbbbbbbbbbb
--waaaaaaaaaaaaaaaaaaaaaaaa
--wbbbbbbbbbbbbbbbbbbbbbbbb
--xaaaaaaaaaaaaaaaaaaaaaaaa
--xbbbbbbbbbbbbbbbbbbbbbbbb
