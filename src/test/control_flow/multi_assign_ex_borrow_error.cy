x := []int{1, 2}
r, q := &&x, 1
y := &&x
print(r.len())
print(q)

--cytest: error
--CompileError: This needs exclusive access to `x`, but another borrow of it is alive.
--
--@MainPath():3:6:
--y := &&x
--     ^~~
--