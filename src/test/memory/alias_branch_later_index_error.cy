-- The marks of the branches end with them, before the index is computed (N-164).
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
    c := d.xs.len() > 1
    print((if (c) d.its() else d.its()[1..])[set(h)])
h := mk('q')
f(h, h)

--cytest: error
--CompileError: A value borrows `d` behind a reference, but a later index or argument could change the place before the borrow is used. Compute that index or argument in a statement before this one.
--
--@MainPath():16:19:
--    print((if (c) d.its() else d.its()[1..])[set(h)])
--                  ^
--
