-- A borrow given to an outer local in a block stays with the old one: the block may not run.
xs := []int{1, 2}
x := 1
var r &int = &xs[0]
if x == 2:
    r = &x
xs << 3
print(r.*)

--cytest: error
--CompileError: This needs exclusive access to `xs`, but another borrow of it is alive.
--
--@MainPath():7:1:
--xs << 3
--^~
--
