-- A later argument is computed after the call, which marks nothing (N-168).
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
fn go(scope d ^E) -> scope [&]str: return d.its()
fn two(s &str, n int) -> str: return s.*
fn f(d ^E, h ^E):
    print(two(&go(d)[0], set(h)))
h := mk('q')
f(h, h)

--cytest: error
--CompileError: A value borrows `d` behind a reference, but a later index or argument could change the place before the borrow is used. Compute that index or argument in a statement before this one.
--
--@MainPath():17:19:
--    print(two(&go(d)[0], set(h)))
--                  ^
--
