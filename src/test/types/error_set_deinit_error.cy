-- An error set cannot have a `@deinit`: its values are copied as bits and never destructed. It crashed the compiler
-- (N-262).
type Er error:
    case a
    case b
fn (&Er) @deinit():
    print('d')

fn f():
    e := Er.a
    g := e
f()

--cytest: error
--CompileError: An error set cannot have a `@deinit`: its values are copied as bits and never destructed.
--
--@MainPath():6:10:
--fn (&Er) @deinit():
--         ^~~~~~~
--
