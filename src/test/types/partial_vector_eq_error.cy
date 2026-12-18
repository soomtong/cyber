a := [..3]int{1, 2}
b := [..3]int{1, 2}
print(a != b)

--cytest: error
--CompileError: `[..3]int` has no `==` operator.
--
--@MainPath():3:7:
--print(a != b)
--      ^~~~~~
--
