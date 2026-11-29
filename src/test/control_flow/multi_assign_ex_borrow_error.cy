x := []int{1, 2}
r, q := &&x, 1
y := &&x
print(r.len())
print(q)

--cytest: error
--CompileError: Expected exclusive access. There is another active borrow to `x`.
--
--@MainPath():3:6:
--y := &&x
--     ^~~
--