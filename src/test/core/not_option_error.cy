idx := 'a'.index('b')
if not idx:
    print(1)

--cytest: error
--CompileError: `not` takes a `bool`, found `?int`. For an option, compare with `none` (`x == none`) or unwrap it with `if x |v|:`.
--
--@MainPath():2:4:
--if not idx:
--   ^~~~~~~
--