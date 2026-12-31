-- `meta.log` runs only at compile time. In a function body it is a compile error with a hint, not an internal error
-- of the code generator (N-315).
use meta

fn g() -> int:
    meta.log(3)
    return 1

print(g())

--cytest: error
--CompileError: `meta.log` runs only at compile time. Write `#meta.log(...)` to run it when the code compiles.
--
--@MainPath():6:5:
--    meta.log(3)
--    ^~~~~~~~~~~
--
