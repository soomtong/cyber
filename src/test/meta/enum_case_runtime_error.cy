-- A compile-time function that returns a value, called in a function body, points to `#{...}` (N-315).
use meta

type E enum:
    case a
    case b

fn g() -> int:
    c := meta.enum_case(E.b)
    return 1

print(g())

--cytest: error
--CompileError: `meta.enum_case` runs only at compile time. Write `#{meta.enum_case(...)}` to compute it when the code compiles.
--
--@MainPath():9:10:
--    c := meta.enum_case(E.b)
--         ^~~~~~~~~~~~~~~~~~~
--
