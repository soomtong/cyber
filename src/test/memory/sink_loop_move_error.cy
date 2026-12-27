fn eats(sink s str) -> int:
    return s.len()
u := 'a' + 'b'
for 0..2 |i|:
    _ = eats(u)

--cytest: error
--CompileError: Cannot move `u` here: it is declared outside the loop, and the next iteration reads it. A loop body can move it where it then leaves the loop with `break` or `return`, or gives it a value again. Borrow it with `&u`.
--
--@MainPath():5:14:
--    _ = eats(u)
--             ^
--
