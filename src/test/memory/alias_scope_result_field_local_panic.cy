-- A local that keeps a borrow read out of the struct that a `scope` call returned (N-167).
type E:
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
fn rs(scope d ^E) -> scope WS: return WS{p: d.its()}
fn f(d ^E, h ^E):
    k := &rs(d).p[0]
    _ = set(h)
    print(k.*)
h := mk('q')
f(h, h)

--cytest: panic
--panic: Cannot change `h.xs` while a local borrows `d`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():12:5 set:
--    h.xs = {'zz', 'y'}
--    ^
--@MainPath():17:9 f:
--    _ = set(h)
--        ^
--@MainPath():20:1 main:
--f(h, h)
--^
