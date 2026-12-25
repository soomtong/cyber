-- A call that takes a borrow read out of the struct that a `scope` call returned (N-167).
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
fn rw(scope d ^E) -> scope W: return W{p: &d.xs[0]}
fn use1(s &str, h ^E) -> str:
    _ = set(h)
    return s.*
fn f(d ^E, h ^E):
    print(use1(rw(d).p, h))
h := mk('q')
f(h, h)

--cytest: panic
--panic: Cannot change `h.xs` while a call or a loop up the stack borrows `rw(d).p`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:5 set:
--    h.xs = {'zz', 'y'}
--    ^
--@MainPath():16:9 use1:
--    _ = set(h)
--        ^
--@MainPath():19:11 f:
--    print(use1(rw(d).p, h))
--          ^
--@MainPath():21:1 main:
--f(h, h)
--^
