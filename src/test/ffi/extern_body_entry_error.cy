use c

#[extern]
fn twice(a int) -> int:
    return a * 2

f := spawn twice(3)

--cytest: error
--CompileError: An extern function with a body can not be the entry of `spawn`. Call it from a function instead: `spawn run(...)` with `fn run(...)` that calls `twice`.
--
--@MainPath():7:12:
--f := spawn twice(3)
--           ^~~~~
--
