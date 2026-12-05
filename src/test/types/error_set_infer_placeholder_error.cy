-- `Infer` stands for `%E` only while a parameter type is inferred. Written as a type, it is not an error set.
fn f(x Infer!int) -> int:
    return 1

--cytest: error
--CompileError: The type before `!` in `E!T` must be an error set, and `Infer` is not one. Declare one with `type E error:`, or write `!T` for a result with any error.
--
--@MainPath():2:8:
--fn f(x Infer!int) -> int:
--       ^~~~~
--
