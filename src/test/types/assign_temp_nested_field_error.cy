-- A field of a field of a temporary value is not a place either, with an operator assignment too.
type I:
    a int

type T:
    i I

fn mk() -> T:
    return T{i: I{a: 1}}

mk().i.a += 3

--cytest: error
--CompileError: Cannot assign to a field of a temporary value. Assign the value to a variable first.
--
--@MainPath():11:1:
--mk().i.a += 3
--^~~~~~
--
