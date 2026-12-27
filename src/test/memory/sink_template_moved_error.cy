fn eatg(sink x %T) -> int:
    return 1
s := 'a' + 's'
_ = eatg(s)
print(s)

--cytest: error
--CompileError: `s` was moved at 4:10. Borrow it with `&s` or clone it to use it here.
--
--@MainPath():5:7:
--print(s)
--      ^
--
