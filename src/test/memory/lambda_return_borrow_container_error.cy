-- `?&T` and a struct with a borrow member are borrow containers.
type Holder:
    r &int

f := fn(p &int) -> Holder:
    return {r=p}

v := 1
print(f(&v).r.*)

--cytest: error
--CompileError: A lambda can not return a borrow container (`Holder`). Declare a named function with a `scope` parameter and a `scope` return type.
--
--@MainPath():5:20:
--f := fn(p &int) -> Holder:
--                   ^~~~~~
--