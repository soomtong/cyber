xs := []int{1, 2}
print(xs[0, 1])

--cytest: error
--CompileError: `[]int` takes 1 index in `[]`, found 2.
--
--@MainPath():2:7:
--print(xs[0, 1])
--      ^~~~~~~~
--