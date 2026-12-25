-- A loop over the span of a list behind a reference (N-162).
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
fn f(d ^E, h ^E):
    for d.xs.span() |x|:
        _ = set(h)
        print(x)
h := mk('q')
f(h, h)

--cytest: panic
--panic: Cannot change `h.xs` while a call or a loop up the stack borrows `d.xs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:5 set:
--    h.xs = {'zz', 'y'}
--    ^
--@MainPath():16:13 f:
--        _ = set(h)
--            ^
--@MainPath():19:1 main:
--f(h, h)
--^
