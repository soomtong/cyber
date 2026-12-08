-- A borrow given to an outer local in a block stays with the old one: the block may not run.
xs := []int{1, 2}
x := 1
var r &int = &xs[0]
if x == 2:
    r = &x
xs << 3
print(r.*)

--cytest: error
--CompileError: Expected exclusive access. There is another active borrow to `xs`.
--
--@MainPath():7:1:
--xs << 3
--^~
--
