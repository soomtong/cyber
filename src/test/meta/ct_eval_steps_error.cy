fn spin(n int) -> int:
    s := 0
    for 0..n |i|:
        s += 1
    return s

-- Compile-time evaluation has a step limit, like the fuel of the VM: loop iterations and calls count.
const N = spin(2000000)

--cytest: error
--CompileError: Compile-time evaluation takes too many steps. A compile can take at most 1000000 loop iterations and calls at compile time. Move the work to run time.
--
--@MainPath():3:5:
--    for 0..n |i|:
--    ^~~~~~~~~~~~~
--@MainPath():8:11:
--const N = spin(2000000)
--          ^~~~~~~~~~~~~
--
