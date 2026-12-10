-- A local can not keep a borrow of a reference that a call returns: the reference is released when the statement
-- ends (N-19).
type M:
    xs []str

fn mk() -> ^M:
    return ^M{xs={'a'}}

var r &M = mk()
print(r.xs.len())

--cytest: error
--CompileError: Cannot assign to local `r` with a value that has a shorter lifetime.
--
--@MainPath():9:12:
--var r &M = mk()
--           ^~~~
--
