use test

a := 123
test.eq(123, foo(a))
a

fn foo(sink a int) -> int:
    return a

--cytest: error
--CompileError: `a` was moved at 4:18. Borrow it with `&a` or clone it to use it here.
--
--@MainPath():5:1:
--a
--^
--