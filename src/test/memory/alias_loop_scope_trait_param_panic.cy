-- A loop over what a `scope d ^Dyn[T]` call returned (N-162).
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
fn god(scope d ^Dyn[T]) -> scope [&]str: return d.its()
fn f(d ^Dyn[T], h ^E):
    for god(d) |x|:
        _ = set(h)
        print(x)
h := mk('q')
f(h, h)

--cytest: panic
--panic: Cannot change `h.xs` while a call or a loop up the stack borrows `d`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():15:5 set:
--    h.xs = {'zz', 'y'}
--    ^
--@MainPath():20:13 f:
--        _ = set(h)
--            ^
--@MainPath():23:1 main:
--f(h, h)
--^
