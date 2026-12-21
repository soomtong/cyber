xs := []int{1, 2, 3}
print(xs[0..1, 2])

--cytest: error
--CompileError: A range is the only index of a slice: `a[1..3]`, not `a[1..3, 0]`.
--
--@MainPath():2:10:
--print(xs[0..1, 2])
--         ^~~~
--
