a := Array[int]{1, 2, 3}
ex := &&a
print(a.len())
ex << 4

--cytest: error
--CompileError: Cannot borrow `a` while an exclusive borrow of it is alive.
--
--@MainPath():3:7:
--print(a.len())
--      ^
--
