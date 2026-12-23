-- The index replaces the list whose span is indexed (N-163).
fn grow(p &&[]str) -> int:
    p.* = {'n'}
    return 0
var l []str = {'a' + 'aaaaaaaaaaaaaaaaaaaaaaaa'}
print(l.span()[grow(&&l)])

--cytest: error
--CompileError: Cannot borrow `l` exclusively in a call that also borrows `l.span()`: the call can grow or clear it and move what the borrow points to. Read `l.span()` into a local first.
--
--@MainPath():6:21:
--print(l.span()[grow(&&l)])
--                    ^~~
--
