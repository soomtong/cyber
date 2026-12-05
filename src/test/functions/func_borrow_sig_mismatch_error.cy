-- A function is borrowed as an `&OpaqueFunc[F]` only when its signature stands for `F`.
fn opt_run(op &OpaqueFunc[fn() -> ?%T]) -> ?T:
    return op()

print(opt_run(|_| 5))

--cytest: error
--CompileError: Expected type `&OpaqueFunc[fn() -> ?int]`. Found `fn() -> int`.
--
--@MainPath():5:15:
--print(opt_run(|_| 5))
--              ^~~~~
--
