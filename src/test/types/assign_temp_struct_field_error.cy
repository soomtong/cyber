type T:
    a int

fn mk() -> T:
    return T{a: 1}

mk().a = 3

--cytest: error
--CompileError: Cannot assign to a field of a temporary value. Assign the value to a variable first.
--
--@MainPath():7:1:
--mk().a = 3
--^~~~
--
