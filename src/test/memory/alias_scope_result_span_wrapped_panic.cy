-- A span of an element that a `scope` call returned from a `^T` given by value (N-160 review).
type E:
    ls [][]str
    xs []str
fn mk(s str) -> ^E: return ^E{ls: {{s + 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'}}, xs: {s + 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'}}
fn go(scope d ^E) -> scope [&][]str: return d.ls.span()
fn gx(scope d ^E) -> scope [&]str: return d.xs.span()
fn viar(scope d &^E) -> scope [&]str: return d.*.xs.span()
fn sub(scope s [&]str) -> scope [&]str: return s[0..1]
fn fst(scope s &[]str) -> scope &str: return &s.*[0]
fn wipe(h ^E):
    h.ls = {}
    h.xs = {'zz', 'y'}
fn use2(s [&]str, h ^E) -> str:
    wipe(h)
    return s[0]
fn use1(s &str, h ^E) -> str:
    wipe(h)
    return s.*
type W:
    p [&]str
type W1:
    p &str
type W2:
    k int
    p &str
type HD:
    m ^E
global G HD = HD{m: mk('g')}
fn swap() -> int:
    G.m = mk('n')
    return 1
fn usew(w W, h ^E) -> str:
    wipe(h)
    return w.p[0]
fn usew1(w W1, h ^E) -> str:
    wipe(h)
    return w.p.*
fn usew2(w W2) -> str: return w.p.*
fn usew2h(w W2, h ^E) -> str:
    wipe(h)
    return w.p.*
fn f(d ^E, h ^E):
    print(usew(W{p: go(d)[0].span()}, h))
h := mk('q')
f(h, h)

--cytest: panic
--panic: Cannot change `h.ls` while a call or a loop up the stack borrows `d`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:5 wipe:
--    h.ls = {}
--    ^
--@MainPath():34:5 usew:
--    wipe(h)
--    ^
--@MainPath():44:11 f:
--    print(usew(W{p: go(d)[0].span()}, h))
--          ^
--@MainPath():46:1 main:
--f(h, h)
--^
