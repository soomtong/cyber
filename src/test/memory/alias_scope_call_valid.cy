-- What the checks of N-161 ~ N-168 leave alone.
type T trait:
    fn its() -> scope [&]str
type E:
    with T
    xs []str
fn (scope &E) its() -> scope [&]str: return self.xs.span()
fn (scope &E) res() -> scope ![&]str: return self.xs.span()
type W:
    p &str
type WS:
    p [&]str
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaa', s + 'bbbbbbbbbbbbbbbbbbbbbbbb'}}
fn set(h ^E) -> int:
    h.xs = {'zz', 'y'}
    return 0
fn go(scope d ^E) -> scope [&]str: return d.its()
fn rw(scope d ^E) -> scope W: return W{p: &d.xs[0]}
fn god(scope d ^Dyn[T]) -> scope [&]str: return d.its()
fn no() -> int: return 0
type TWO:
    a []str
    b []str
fn f(d ^E, h ^E, dd ^Dyn[T]) -> !void:
    -- A method marks its receiver to the end of the statement, so the index can call.
    print(d.its()[no()])
    print(d.res()![no()])
    print(d.its()[0..no() + 1][0])
    print(go(d)[d.xs.len() - 1])
    for go(d) |x|: print(x)
    for god(dd) |x|: print(x)
    for d.xs.span() |x|: print(x)
    print(rw(d).p.*)
    s := d.res()!
    print(s[0])
    k := rw(d).p
    print(k.*)
    -- The borrows ended.
    _ = set(h)
    d.xs[0] = go(d)[1]
    d.xs.append(go(d)[0])
    print(d.xs.len())
h := mk('q')
f(h, h, h)!
t := TWO{a: {'a'}, b: {'b'}}
print(t.a.span()[t.b.pop().?.len() - 1])

--cytest: pass
--qaaaaaaaaaaaaaaaaaaaaaaaa
--qaaaaaaaaaaaaaaaaaaaaaaaa
--qaaaaaaaaaaaaaaaaaaaaaaaa
--qbbbbbbbbbbbbbbbbbbbbbbbb
--qaaaaaaaaaaaaaaaaaaaaaaaa
--qbbbbbbbbbbbbbbbbbbbbbbbb
--qaaaaaaaaaaaaaaaaaaaaaaaa
--qbbbbbbbbbbbbbbbbbbbbbbbb
--qaaaaaaaaaaaaaaaaaaaaaaaa
--qbbbbbbbbbbbbbbbbbbbbbbbb
--qaaaaaaaaaaaaaaaaaaaaaaaa
--qaaaaaaaaaaaaaaaaaaaaaaaa
--qaaaaaaaaaaaaaaaaaaaaaaaa
--3
--a
