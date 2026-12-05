-- A lambda with a block that infers a result type and can reach its end needs a `return` there.
fn run(op &OpaqueFunc[fn() -> %T]) -> T:
    return op()

n := 3
a := run(|_|):
    if n > 2:
        return 1
print(a)

--cytest: error
--CompileError: Missing return statement.
--
--@MainPath():6:10:
--a := run(|_|):
--         ^~~
--
