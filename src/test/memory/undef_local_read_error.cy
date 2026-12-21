fn f() -> int:
    var s str = undef
    return s.len()

print(f())

--cytest: error
--CompileError: `s` has no value yet: it was declared with `undef` at 2:17. Assign it a value first.
--
--@MainPath():3:12:
--    return s.len()
--           ^
--
