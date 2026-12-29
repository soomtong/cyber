-- An enum without payloads cannot have a `@deinit`: each use of a case copies it as bits, and nothing destructs it.
-- It crashed the compiler (N-262).
type E enum:
    case a
    case b
fn (&E) @deinit():
    print('d')

fn f():
    e := E.a
    g := e
f()

--cytest: error
--CompileError: An enum without payloads cannot have a `@deinit`: its values are copied as bits and never destructed.
--
--@MainPath():6:1:
--fn (&E) @deinit():
--^~~~~~~~~~~~~~~~~~
--@MainPath():3:1:
--type E enum:
--^~~~~~~~~~~~
--
