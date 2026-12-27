fn eatg(sink x %T) -> int:
    return 1
a := 'a' + 'b'
r := &a
_ = eatg(a)
print(r)

--cytest: error
--CompileError: Cannot move `a` while a borrow of it is alive.
--
--@MainPath():5:10:
--_ = eatg(a)
--         ^
--
