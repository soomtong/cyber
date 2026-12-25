-- The index replaces the reference that the receiver was read from (N-163).
type E:
    xs []str
fn (scope &E) its() -> scope [&]str: return self.xs.span()
fn (scope &E) res() -> scope ![&]str: return self.xs.span()
type W:
    p &str
type WS:
    p [&]str
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaa', s + 'bbbbbbbbbbbbbbbbbbbbbbbb'}}
fn swap(p &&^E) -> int:
    p.* = mk('n')
    return 0
fn f():
    var d ^E = mk('m')
    for d.its()[swap(&&d)..] |x|: print(x)
f()

--cytest: error
--CompileError: Cannot borrow `d` exclusively in a call that also borrows `d.its()`. The call can grow or clear it and move what the borrow points to. Read `d.its()` into a local first.
--
--@MainPath():16:22:
--    for d.its()[swap(&&d)..] |x|: print(x)
--                     ^~~
--
