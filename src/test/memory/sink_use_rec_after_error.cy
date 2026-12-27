use test

s := S{a: 123}
test.eq(123, s.foo())
s.foo()

type S:
    a int

fn (sink S) foo() -> int:
    return symbol.a

--cytest: error
--CompileError: `s` was moved at 4:14. Borrow it with `&s` or clone it to use it here.
--
--@MainPath():5:1:
--s.foo()
--^
--