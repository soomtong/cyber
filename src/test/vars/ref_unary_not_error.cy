f := true
r := &f
print(not r)

--cytest: error
--CompileError: Cannot use `not` on `&bool`. Dereference it first: `not r.*`.
--
--@MainPath():3:7:
--print(not r)
--      ^~~~~
--
