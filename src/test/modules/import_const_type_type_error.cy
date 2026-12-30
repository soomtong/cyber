-- A constant of the type `type` in another module, first read from this one. The hint quotes its name from the
-- module that declares it (N-280).
use m './test_mods/const_type_late.cy'

fn main():
    var x m.Box.T = 1
    print(x)

--cytest: error
--CompileError: A constant cannot have the type `type`. Declare a type alias: `type Box::T = ...`.
--
--@AbsPath(src/test/modules/test_mods/const_type_late.cy):44:14:
--const Box::T type = int
--             ^~~~
--
