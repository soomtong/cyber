fn id(scope s [&]int) -> scope [&]int:
    return s

fn main():
    h := id({11, 22, 33})
    print(h[0])

--cytest: error
--CompileError: Cannot assign to local `h` with a value that has a shorter lifetime.
--
--@MainPath():5:10:
--    h := id({11, 22, 33})
--         ^~~~~~~~~~~~~~~~
--
