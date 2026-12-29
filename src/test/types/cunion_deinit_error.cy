-- A `cunion` cannot have a `@deinit`, which never ran (N-262).
type U cunion:
    case a int
    case b float
fn (&U) @deinit():
    pass

u := U.a(1)
_ = u

--cytest: error
--CompileError: A `cunion` cannot have a `@deinit`: its values are copied as bits and never destructed.
--
--@MainPath():5:1:
--fn (&U) @deinit():
--^~~~~~~~~~~~~~~~~~
--@MainPath():2:1:
--type U cunion:
--^~~~~~~~~~~~~~
--
