fn both(a [&]int, b &&[]int):
    b.append(a[0])

xs := []int{5, 6}
both(xs, &&xs)

--cytest: error
--CompileError: Cannot pass an exclusive borrow of `xs` together with another argument that borrows `xs`.
--
--@MainPath():5:10:
--both(xs, &&xs)
--         ^~~~
--