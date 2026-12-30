-- A constant of the type `type` is an error that names the type alias, also in a Debug build, which panicked (N-280).
const T type = int

fn main():
    print(1)

--cytest: error
--CompileError: A constant cannot have the type `type`. Declare a type alias: `type T = ...`.
--
--@MainPath():2:9:
--const T type = int
--        ^~~~
--
