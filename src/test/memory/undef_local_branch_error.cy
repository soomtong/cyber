fn f(c bool) -> int:
    var s str = undef
    if c:
        s = 'a'
    else:
        s = 'b'
    return s.len()

print(f(true))

--cytest: error
--CompileError: Cannot assign to `s` here: it has no value yet (`undef` at 2:17) and it is declared in an outer block, so a path could leave it without one. Assign it in the block that declares it.
--
--@MainPath():4:9:
--        s = 'a'
--        ^
--
