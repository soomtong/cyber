-- A field of the value of a branch, then a later index (N-164).
type T trait:
    fn its() -> scope [&]str
type E:
    with T
    xs []str
fn (scope &E) its() -> scope [&]str: return self.xs.span()
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaa', s + 'bbbbbbbbbbbbbbbbbbbbbbbb'}}
fn set(h ^E) -> int:
    h.xs = {'zz', 'y'}
    return 0
type WS:
    p [&]str
fn rws(scope d ^E) -> scope WS: return WS{p: d.its()}
fn f(d ^E, h ^E):
    c := d.xs.len() > 1
    print((if (c) rws(d) else rws(h)).p[set(h)])
h := mk('q')
f(h, h)

--cytest: error
--CompileError: A value borrows `d` behind a reference, but a later index or argument could change the place before the borrow is used. Compute that index or argument in a statement before this one.
--
--@MainPath():17:23:
--    print((if (c) rws(d) else rws(h)).p[set(h)])
--                      ^
--
