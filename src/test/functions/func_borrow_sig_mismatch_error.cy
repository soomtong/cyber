-- A function is borrowed as an `&OpaqueFunc[F]` only when its signature stands for `F`.
fn opt_run(op &OpaqueFunc[fn() -> ?%T]) -> ?T:
    return op()

fn five() -> int:
    return 5

print(opt_run(five))

--cytest: error
--CompileError: Expected type `&OpaqueFunc[fn() -> ?int]`. Found `fn() -> int`.
--
--@MainPath():8:15:
--print(opt_run(five))
--              ^~~~
--
