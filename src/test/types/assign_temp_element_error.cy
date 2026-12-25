-- An element of an array that is a field of a temporary value: the write would be lost.
type T:
    v [3]int

fn mk() -> T:
    return T{v: [3]int{1, 2, 3}}

mk().v[1] = 5

--cytest: error
--CompileError: Cannot assign to an element of a temporary value. Assign the value to a variable first.
--
--@MainPath():8:1:
--mk().v[1] = 5
--^~~~~~
--
